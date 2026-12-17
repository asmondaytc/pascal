unit Story;

{$mode objfpc}{$H+}

{ Flags and quest stages.

  A flag is a stable name: item.knife, npc.bandit, talk.mara.hello.
  Display text never becomes a flag, so a spelling fix does not move a save.
  A quest file names the stages and the conditions that advance them.
  The conditions are the same words dialogue uses.

  when has 3 -> carried
  when flag item.knife -> carried
  when dead bandit -> carried
  when talk mara.hello -> rumor

  "has" reads the bag and the equipped gear. "dead" is the flag npc.bandit.
  "talk" is the flag talk.mara.hello, set when that node is shown.
  Entering a stage sets quest.<id>.<stage>. }

interface

uses
  Entity, Items;

const
  MAX_FLAGS = 64;
  MAX_QUESTS = 16;
  MAX_STAGES = 8;
  MAX_TRANS = 4;

type
  TCondKind = (ckHas, ckFlag, ckDead, ckTalk);

  TTrans = record
    Kind: TCondKind;
    ItemID: Integer;
    Name: string;
    Next: string;
  end;

  TStage = record
    ID: string;
    Journal: string;
    Count: Integer;
    Trans: array[0..MAX_TRANS - 1] of TTrans;
  end;

  TQuest = record
    ID: string;
    Title: string;
    Count: Integer;
    At: Integer;
    Stages: array[0..MAX_STAGES - 1] of TStage;
  end;

  TStory = record
    FlagCount: Integer;
    Flags: array[0..MAX_FLAGS - 1] of string;
    Count: Integer;
    Quests: array[0..MAX_QUESTS - 1] of TQuest;
  end;

procedure ClearStory(var Story: TStory);
procedure ResetProgress(var Story: TStory);
function LoadQuests(var Story: TStory; const FileName: string; out Error: string): Boolean;
function SetFlag(var Story: TStory; const Name: string): Boolean;
function HasFlag(const Story: TStory; const Name: string): Boolean;
function QuestStage(const Story: TStory; const ID: string): string;
function Advance(var Story: TStory; const Inv: TInventory; WeaponID, ArmorID: Integer;
  out Note: string): Boolean;
procedure MarkStages(var Story: TStory);
procedure ApplyFlags(var Ents: TEntityList; const Story: TStory);

implementation

uses
  SysUtils;

function FlagNameOk(const Name: string): Boolean;
begin
  Result := (Name <> '') and (Pos(' ', Name) = 0);
end;

procedure ClearStory(var Story: TStory);
var
  I: Integer;
begin
  Story.FlagCount := 0;
  Story.Count := 0;
  for I := 0 to MAX_FLAGS - 1 do
    Story.Flags[I] := '';
  for I := 0 to MAX_QUESTS - 1 do
  begin
    Story.Quests[I].ID := '';
    Story.Quests[I].Title := '';
    Story.Quests[I].Count := 0;
    Story.Quests[I].At := 0;
  end;
end;

procedure ResetProgress(var Story: TStory);
var
  I: Integer;
begin
  Story.FlagCount := 0;
  for I := 0 to MAX_FLAGS - 1 do
    Story.Flags[I] := '';
  for I := 0 to Story.Count - 1 do
    Story.Quests[I].At := 0;
end;

function FindQuest(const Story: TStory; const ID: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Story.Count - 1 do
    if CompareText(Story.Quests[I].ID, ID) = 0 then
      Exit(I);
end;

function FindStage(const Quest: TQuest; const ID: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Quest.Count - 1 do
    if CompareText(Quest.Stages[I].ID, ID) = 0 then
      Exit(I);
end;

function SetFlag(var Story: TStory; const Name: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if not FlagNameOk(Name) then
    Exit;
  for I := 0 to Story.FlagCount - 1 do
    if CompareText(Story.Flags[I], Name) = 0 then
      Exit(True);
  if Story.FlagCount >= MAX_FLAGS then
    Exit;
  Story.Flags[Story.FlagCount] := Name;
  Inc(Story.FlagCount);
  Result := True;
end;

function HasFlag(const Story: TStory; const Name: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Story.FlagCount - 1 do
    if CompareText(Story.Flags[I], Name) = 0 then
      Exit(True);
end;

function QuestStage(const Story: TStory; const ID: string): string;
var
  Q: Integer;
begin
  Result := '';
  Q := FindQuest(Story, ID);
  if Q < 0 then
    Exit;
  if Story.Quests[Q].Count < 1 then
    Exit;
  Result := Story.Quests[Q].Stages[Story.Quests[Q].At].ID;
end;

function NextWord(var S: string): string;
var
  I, Start: Integer;
begin
  I := 1;
  while (I <= Length(S)) and (S[I] <= ' ') do
    Inc(I);
  Start := I;
  while (I <= Length(S)) and (S[I] > ' ') do
    Inc(I);
  Result := Copy(S, Start, I - Start);
  S := Copy(S, I, MaxInt);
end;

function CheckLinks(const Story: TStory; const FileName: string; out Error: string): Boolean;
var
  Q, S, T, Next: Integer;
begin
  Result := False;
  for Q := 0 to Story.Count - 1 do
  begin
    if Story.Quests[Q].Count < 1 then
    begin
      Error := FileName + ': quest ' + Story.Quests[Q].ID + ' has no stages';
      Exit;
    end;
    for S := 0 to Story.Quests[Q].Count - 1 do
      for T := 0 to Story.Quests[Q].Stages[S].Count - 1 do
      begin
        Next := FindStage(Story.Quests[Q], Story.Quests[Q].Stages[S].Trans[T].Next);
        if Next < 0 then
        begin
          Error := FileName + ': unknown stage ' + Story.Quests[Q].Stages[S].Trans[T].Next;
          Exit;
        end;
        if Next = S then
        begin
          Error := FileName + ': stage ' + Story.Quests[Q].Stages[S].ID + ' points at itself';
          Exit;
        end;
      end;
  end;
  Result := True;
end;

function LoadQuests(var Story: TStory; const FileName: string; out Error: string): Boolean;
var
  F: Text;
  Line, Word, Rest: string;
  Row, Q, S: Integer;

  function Fail(const Msg: string): Boolean;
  begin
    Error := FileName + ':' + IntToStr(Row) + ': ' + Msg;
    ClearStory(Story);
    Result := False;
  end;

begin
  Result := False;
  Error := '';
  ClearStory(Story);
  Q := -1;
  S := -1;
  Assign(F, FileName);
  try
    Reset(F);
  except
    on E: Exception do
    begin
      Error := 'Could not open ' + FileName + ': ' + E.Message;
      Exit;
    end;
  end;
  try
    Row := 0;
    while not Eof(F) do
    begin
      ReadLn(F, Line);
      Inc(Row);
      Line := Trim(Line);
      if (Line = '') or (Line[1] = ';') then
        Continue;
      if Line[1] = '@' then
      begin
        if Story.Count >= MAX_QUESTS then
          Exit(Fail('too many quests'));
        Rest := Trim(Copy(Line, 2, MaxInt));
        Word := NextWord(Rest);
        if Word = '' then
          Exit(Fail('missing quest id'));
        if FindQuest(Story, Word) >= 0 then
          Exit(Fail('duplicate quest ' + Word));
        Q := Story.Count;
        Story.Quests[Q].ID := Word;
        Story.Quests[Q].Title := Trim(Rest);
        if Story.Quests[Q].Title = '' then
          Story.Quests[Q].Title := Word;
        Story.Quests[Q].Count := 0;
        Story.Quests[Q].At := 0;
        Inc(Story.Count);
        S := -1;
      end
      else
      begin
        Word := NextWord(Line);
        if CompareText(Word, 'stage') = 0 then
        begin
          if Q < 0 then
            Exit(Fail('stage before a quest'));
          Rest := Trim(Line);
          if (Rest = '') or (Pos(' ', Rest) > 0) then
            Exit(Fail('stage needs one id'));
          if Story.Quests[Q].Count >= MAX_STAGES then
            Exit(Fail('too many stages'));
          if FindStage(Story.Quests[Q], Rest) >= 0 then
            Exit(Fail('duplicate stage ' + Rest));
          S := Story.Quests[Q].Count;
          Story.Quests[Q].Stages[S].ID := Rest;
          Story.Quests[Q].Stages[S].Journal := '';
          Story.Quests[Q].Stages[S].Count := 0;
          Inc(Story.Quests[Q].Count);
        end
        else if CompareText(Word, 'journal') = 0 then
        begin
          if S < 0 then
            Exit(Fail('journal before a stage'));
          Rest := Trim(Line);
          if Story.Quests[Q].Stages[S].Journal = '' then
            Story.Quests[Q].Stages[S].Journal := Rest
          else if Rest <> '' then
            Story.Quests[Q].Stages[S].Journal := Story.Quests[Q].Stages[S].Journal + ' ' + Rest;
        end
        else if CompareText(Word, 'when') = 0 then
        begin
          if S < 0 then
            Exit(Fail('when before a stage'));
          if Story.Quests[Q].Stages[S].Count >= MAX_TRANS then
            Exit(Fail('too many transitions'));
          Rest := Line;
          if Pos('->', Rest) = 0 then
            Exit(Fail('transition needs -> stage'));
          Word := Trim(Copy(Rest, 1, Pos('->', Rest) - 1));
          Rest := Trim(Copy(Rest, Pos('->', Rest) + 2, MaxInt));
          if (Rest = '') or (Pos(' ', Rest) > 0) then
            Exit(Fail('transition needs one stage id'));
          with Story.Quests[Q].Stages[S].Trans[Story.Quests[Q].Stages[S].Count] do
          begin
            Next := Rest;
            ItemID := 0;
            Name := '';
            Line := Word;
            Word := NextWord(Line);
            Line := Trim(Line);
            if CompareText(Word, 'has') = 0 then
            begin
              Kind := ckHas;
              ItemID := StrToIntDef(Line, 0);
              if (ItemID < 1) or (Pos(' ', Line) > 0) then
                Exit(Fail('bad item id'));
            end
            else if (CompareText(Word, 'flag') = 0) or (CompareText(Word, 'dead') = 0) or
                    (CompareText(Word, 'talk') = 0) then
            begin
              if (Line = '') or (Pos(' ', Line) > 0) then
                Exit(Fail('bad condition'));
              Name := Line;
              if CompareText(Word, 'flag') = 0 then
                Kind := ckFlag
              else if CompareText(Word, 'dead') = 0 then
                Kind := ckDead
              else
                Kind := ckTalk;
            end
            else
              Exit(Fail('unknown condition ' + Word));
          end;
          Inc(Story.Quests[Q].Stages[S].Count);
        end
        else
          Exit(Fail('unknown line'));
      end;
    end;
  finally
    Close(F);
  end;
  if not CheckLinks(Story, FileName, Error) then
  begin
    ClearStory(Story);
    Exit;
  end;
  Result := True;
end;

function Holds(const Inv: TInventory; WeaponID, ArmorID, ID: Integer): Boolean;
begin
  Result := HasItem(Inv, ID, 1) or (WeaponID = ID) or (ArmorID = ID);
end;

function CondMet(const Story: TStory; const Step: TTrans; const Inv: TInventory;
  WeaponID, ArmorID: Integer): Boolean;
begin
  case Step.Kind of
    ckHas:
      Result := Holds(Inv, WeaponID, ArmorID, Step.ItemID);
    ckFlag:
      Result := HasFlag(Story, Step.Name);
    ckDead:
      Result := HasFlag(Story, 'npc.' + Step.Name);
    ckTalk:
      Result := HasFlag(Story, 'talk.' + Step.Name);
  else
    Result := False;
  end;
end;

function Advance(var Story: TStory; const Inv: TInventory; WeaponID, ArmorID: Integer;
  out Note: string): Boolean;
var
  Guard, Q, T, Next: Integer;
  Moved: Boolean;
  Line: string;
begin
  Result := False;
  Note := '';
  Guard := 0;
  repeat
    Moved := False;
    Inc(Guard);
    for Q := 0 to Story.Count - 1 do
      for T := 0 to Story.Quests[Q].Stages[Story.Quests[Q].At].Count - 1 do
        if CondMet(Story, Story.Quests[Q].Stages[Story.Quests[Q].At].Trans[T],
          Inv, WeaponID, ArmorID) then
        begin
          Next := FindStage(Story.Quests[Q],
            Story.Quests[Q].Stages[Story.Quests[Q].At].Trans[T].Next);
          if (Next >= 0) and (Next <> Story.Quests[Q].At) then
          begin
            Story.Quests[Q].At := Next;
            SetFlag(Story, 'quest.' + Story.Quests[Q].ID + '.' +
              Story.Quests[Q].Stages[Next].ID);
            Line := Story.Quests[Q].Title;
            if Story.Quests[Q].Stages[Next].Journal <> '' then
              Line := Line + ': ' + Story.Quests[Q].Stages[Next].Journal;
            if Note <> '' then
              Note := Note + ' ';
            Note := Note + Line;
            Moved := True;
            Result := True;
            Break;
          end;
        end;
  until not Moved or (Guard > MAX_QUESTS * MAX_STAGES);
end;

procedure MarkStages(var Story: TStory);
var
  Q: Integer;
begin
  for Q := 0 to Story.Count - 1 do
    if Story.Quests[Q].Count > 0 then
      SetFlag(Story, 'quest.' + Story.Quests[Q].ID + '.' +
        Story.Quests[Q].Stages[Story.Quests[Q].At].ID);
end;

procedure ApplyFlags(var Ents: TEntityList; const Story: TStory);
var
  I: Integer;
begin
  for I := 0 to Ents.Count - 1 do
    if Ents.Items[I].Active and (Ents.Items[I].Tag <> '') then
    begin
      if (Ents.Items[I].Kind = etItem) and HasFlag(Story, 'item.' + Ents.Items[I].Tag) then
        RemoveEntity(Ents, I)
      else if (Ents.Items[I].Kind = etNPC) and HasFlag(Story, 'npc.' + Ents.Items[I].Tag) then
        RemoveEntity(Ents, I);
    end;
end;

end.
