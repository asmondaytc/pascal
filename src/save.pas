unit Save;

{$mode objfpc}{$H+}

{ One text slot for the facts that change during play.

  player 14 12
  hp 11 14
  attack 2
  weapon 1
  armor 0
  bag 2 1
  flag item.knife
  flag npc.bandit
  quest oldkey carried

  The map, the catalog, the talk file, and the quest file are loaded
  again. This file is the overlay: where the player stands, what they
  carry, which flags are set, and the stage name of each quest. }

interface

uses
  Items, Story;

function WriteSave(const FileName: string; X, Y, HP, MaxHP, Attack, WeaponID, ArmorID: Integer;
  const Inv: TInventory; const Story: TStory; out Error: string): Boolean;
function ReadSave(const FileName: string; var Story: TStory;
  out X, Y, HP, MaxHP, Attack, WeaponID, ArmorID: Integer;
  var Inv: TInventory; out Error: string): Boolean;

implementation

uses
  SysUtils;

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

function WriteSave(const FileName: string; X, Y, HP, MaxHP, Attack, WeaponID, ArmorID: Integer;
  const Inv: TInventory; const Story: TStory; out Error: string): Boolean;
var
  F: Text;
  Tmp: string;
  I: Integer;
begin
  Result := False;
  Error := '';
  Tmp := FileName + '.tmp';
  Assign(F, Tmp);
  try
    Rewrite(F);
  except
    on E: Exception do
    begin
      Error := 'Could not write ' + FileName + ': ' + E.Message;
      Exit;
    end;
  end;
  try
    WriteLn(F, 'player ', X, ' ', Y);
    WriteLn(F, 'hp ', HP, ' ', MaxHP);
    WriteLn(F, 'attack ', Attack);
    WriteLn(F, 'weapon ', WeaponID);
    WriteLn(F, 'armor ', ArmorID);
    for I := 0 to MAX_SLOTS - 1 do
      if Inv.Slots[I].ID <> 0 then
        WriteLn(F, 'bag ', Inv.Slots[I].ID, ' ', Inv.Slots[I].Count);
    for I := 0 to Story.FlagCount - 1 do
      WriteLn(F, 'flag ', Story.Flags[I]);
    for I := 0 to Story.Count - 1 do
      if Story.Quests[I].Count > 0 then
        WriteLn(F, 'quest ', Story.Quests[I].ID, ' ',
          Story.Quests[I].Stages[Story.Quests[I].At].ID);
  finally
    Close(F);
  end;
  if not RenameFile(Tmp, FileName) then
  begin
    DeleteFile(Tmp);
    Error := 'Could not write ' + FileName;
    Exit;
  end;
  Result := True;
end;

function ReadSave(const FileName: string; var Story: TStory;
  out X, Y, HP, MaxHP, Attack, WeaponID, ArmorID: Integer;
  var Inv: TInventory; out Error: string): Boolean;
var
  F: Text;
  Line, Word, Rest: string;
  Row, Q, Stage, N, Count: Integer;
  Tmp: TStory;
  SeenPlayer, SeenHP, SeenAttack: Boolean;
begin
  Result := False;
  Error := '';
  X := 0;
  Y := 0;
  HP := 0;
  MaxHP := 0;
  Attack := 0;
  WeaponID := 0;
  ArmorID := 0;
  ClearInventory(Inv);
  Tmp := Story;
  ResetProgress(Tmp);
  SeenPlayer := False;
  SeenHP := False;
  SeenAttack := False;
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
      Word := NextWord(Line);
      Rest := Trim(Line);
      if CompareText(Word, 'player') = 0 then
      begin
        if SeenPlayer then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': repeated player';
          Exit;
        end;
        Word := NextWord(Rest);
        X := StrToIntDef(Word, -1);
        Y := StrToIntDef(Trim(Rest), -1);
        if (X < 0) or (Y < 0) or (Pos(' ', Trim(Rest)) > 0) then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': bad player';
          Exit;
        end;
        SeenPlayer := True;
      end
      else if CompareText(Word, 'hp') = 0 then
      begin
        if SeenHP then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': repeated hp';
          Exit;
        end;
        Word := NextWord(Rest);
        HP := StrToIntDef(Word, -1);
        MaxHP := StrToIntDef(Trim(Rest), -1);
        if (HP < 0) or (MaxHP < 1) or (HP > MaxHP) or (Pos(' ', Trim(Rest)) > 0) then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': bad hp';
          Exit;
        end;
        SeenHP := True;
      end
      else if CompareText(Word, 'attack') = 0 then
      begin
        if SeenAttack then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': repeated attack';
          Exit;
        end;
        Attack := StrToIntDef(Rest, -1);
        if (Attack < 0) or (Pos(' ', Rest) > 0) then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': bad attack';
          Exit;
        end;
        SeenAttack := True;
      end
      else if CompareText(Word, 'weapon') = 0 then
      begin
        WeaponID := StrToIntDef(Rest, -1);
        if (WeaponID < 0) or (Pos(' ', Rest) > 0) then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': bad weapon';
          Exit;
        end;
      end
      else if CompareText(Word, 'armor') = 0 then
      begin
        ArmorID := StrToIntDef(Rest, -1);
        if (ArmorID < 0) or (Pos(' ', Rest) > 0) then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': bad armor';
          Exit;
        end;
      end
      else if CompareText(Word, 'bag') = 0 then
      begin
        Word := NextWord(Rest);
        N := StrToIntDef(Word, 0);
        Count := StrToIntDef(Trim(Rest), 0);
        if (N < 1) or (Count < 1) or (Pos(' ', Trim(Rest)) > 0) or
           not GiveItem(Inv, N, Count) then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': bad bag';
          Exit;
        end;
      end
      else if CompareText(Word, 'flag') = 0 then
      begin
        if not SetFlag(Tmp, Rest) then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': bad flag';
          Exit;
        end;
      end
      else if CompareText(Word, 'quest') = 0 then
      begin
        Word := NextWord(Rest);
        Rest := Trim(Rest);
        Q := -1;
        if (Word <> '') and (Rest <> '') and (Pos(' ', Rest) = 0) then
          Q := 0;
        while (Q >= 0) and (Q < Tmp.Count) and (CompareText(Tmp.Quests[Q].ID, Word) <> 0) do
          Inc(Q);
        if (Q < 0) or (Q >= Tmp.Count) then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': unknown quest ' + Word;
          Exit;
        end;
        Stage := 0;
        while (Stage < Tmp.Quests[Q].Count) and
              (CompareText(Tmp.Quests[Q].Stages[Stage].ID, Rest) <> 0) do
          Inc(Stage);
        if Stage >= Tmp.Quests[Q].Count then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': unknown stage ' + Rest;
          Exit;
        end;
        Tmp.Quests[Q].At := Stage;
      end
      else
      begin
        Error := FileName + ':' + IntToStr(Row) + ': unknown line';
        Exit;
      end;
    end;
  finally
    Close(F);
  end;
  if not SeenPlayer or not SeenHP or not SeenAttack then
  begin
    Error := FileName + ': missing player, hp, or attack';
    Exit;
  end;
  MarkStages(Tmp);
  Story := Tmp;
  Result := True;
end;

end.
