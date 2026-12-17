unit Actors;

{$mode objfpc}{$H+}

{ The people and props a game places on a map.

  tag sprite hp attack hostile talk name
  mara person 8 0 no mara.hello Mara
  chest crate 1 0 no chest.lock Lockbox
  bandit person 6 2 yes - Bandit

  sprite is person or crate. hostile is yes or no.
  talk is - when the actor has no conversation.
  The name is the rest of the line, so a spelling change stays here. }

interface

const
  MAX_ACTORS = 32;
  SPRITE_PERSON = 0;
  SPRITE_CRATE = 1;

type
  TActorDef = record
    Used: Boolean;
    Tag: string;
    Sprite: Integer;
    Name: string;
    HP: Integer;
    Attack: Integer;
    Hostile: Boolean;
    Talk: string;
  end;

  TCast = record
    Count: Integer;
    Defs: array[0..MAX_ACTORS - 1] of TActorDef;
  end;

procedure ClearCast(var Cast: TCast);
function LoadCast(var Cast: TCast; const FileName: string; out Error: string): Boolean;
function FindActor(const Cast: TCast; const Tag: string): Integer;

implementation

uses
  SysUtils;

procedure ClearCast(var Cast: TCast);
var
  I: Integer;
begin
  Cast.Count := 0;
  for I := 0 to MAX_ACTORS - 1 do
  begin
    Cast.Defs[I].Used := False;
    Cast.Defs[I].Tag := '';
    Cast.Defs[I].Sprite := SPRITE_PERSON;
    Cast.Defs[I].Name := '';
    Cast.Defs[I].HP := 0;
    Cast.Defs[I].Attack := 0;
    Cast.Defs[I].Hostile := False;
    Cast.Defs[I].Talk := '';
  end;
end;

function FindActor(const Cast: TCast; const Tag: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Cast.Count - 1 do
    if Cast.Defs[I].Used and (CompareText(Cast.Defs[I].Tag, Tag) = 0) then
      Exit(I);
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

function LoadCast(var Cast: TCast; const FileName: string; out Error: string): Boolean;
var
  F: Text;
  Line, Word, Talk: string;
  Row, HP, Attack: Integer;
  Hostile: Boolean;
  Sprite: Integer;
begin
  Result := False;
  Error := '';
  ClearCast(Cast);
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
      if Cast.Count >= MAX_ACTORS then
      begin
        Error := FileName + ':' + IntToStr(Row) + ': too many actors';
        ClearCast(Cast);
        Exit;
      end;
      Word := NextWord(Line);
      if (Word = '') or (FindActor(Cast, Word) >= 0) then
      begin
        Error := FileName + ':' + IntToStr(Row) + ': bad or duplicate tag';
        ClearCast(Cast);
        Exit;
      end;
      Cast.Defs[Cast.Count].Tag := Word;
      Word := NextWord(Line);
      if CompareText(Word, 'person') = 0 then
        Sprite := SPRITE_PERSON
      else if CompareText(Word, 'crate') = 0 then
        Sprite := SPRITE_CRATE
      else
      begin
        Error := FileName + ':' + IntToStr(Row) + ': unknown sprite ' + Word;
        ClearCast(Cast);
        Exit;
      end;
      HP := StrToIntDef(NextWord(Line), -1);
      Attack := StrToIntDef(NextWord(Line), -1);
      Word := NextWord(Line);
      if CompareText(Word, 'yes') = 0 then
        Hostile := True
      else if CompareText(Word, 'no') = 0 then
        Hostile := False
      else
      begin
        Error := FileName + ':' + IntToStr(Row) + ': hostile must be yes or no';
        ClearCast(Cast);
        Exit;
      end;
      Talk := NextWord(Line);
      if (HP < 1) or (Attack < 0) or (Talk = '') or (Trim(Line) = '') then
      begin
        Error := FileName + ':' + IntToStr(Row) + ': bad actor line';
        ClearCast(Cast);
        Exit;
      end;
      if Talk = '-' then
        Talk := '';
      Cast.Defs[Cast.Count].Used := True;
      Cast.Defs[Cast.Count].Sprite := Sprite;
      Cast.Defs[Cast.Count].HP := HP;
      Cast.Defs[Cast.Count].Attack := Attack;
      Cast.Defs[Cast.Count].Hostile := Hostile;
      Cast.Defs[Cast.Count].Talk := Talk;
      Cast.Defs[Cast.Count].Name := Trim(Line);
      Inc(Cast.Count);
    end;
  finally
    Close(F);
  end;
  Result := True;
end;

end.
