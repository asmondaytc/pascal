unit Place;

{$mode objfpc}{$H+}

{ What a map character stands for, other than the engine tiles.

  place n actor mara
  place e actor bandit item key
  place k item knife dirt
  place G barrier quest.oldkey.done

  . grass, , dirt, ~ water, # wall, T tree, and @ the player are engine
  tiles. A place line cannot reuse them. grass or dirt may end a place
  line; grass is the default.

  A barrier is a list of tiles that stay blocked until its flag is set.
  The same list opens them again when a save is loaded. }

interface

uses
  Map, Story;

const
  MAX_BARRIERS = 128;

type
  TPlaceKind = (pkEmpty, pkActor, pkItem, pkBoth, pkBarrier);
  TGroundWord = (gdGrass, gdDirt);

  TPlace = record
    Kind: TPlaceKind;
    Actor: string;
    Item: string;
    Flag: string;
    Ground: TGroundWord;
  end;

  TLegend = array[0..255] of TPlace;

  TBarriers = record
    Count: Integer;
    X, Y: array[0..MAX_BARRIERS - 1] of Integer;
    Flag: array[0..MAX_BARRIERS - 1] of string;
  end;

procedure ClearLegend(var Legend: TLegend);
function ParsePlace(var Legend: TLegend; const Line: string; out Error: string): Boolean;
procedure ClearBarriers(var Bars: TBarriers);
function AddBarrier(var Bars: TBarriers; X, Y: Integer; const Flag: string): Boolean;
procedure ApplyBarriers(var AMap: TGameMap; const Bars: TBarriers; const AStory: TStory;
  GateID: Integer);

implementation

uses
  SysUtils;

function EngineTile(Ch: Char): Boolean;
begin
  Result := (Ch = '.') or (Ch = ',') or (Ch = '~') or (Ch = '#') or
    (Ch = 'T') or (Ch = '@');
end;

procedure ClearLegend(var Legend: TLegend);
var
  I: Integer;
begin
  for I := 0 to 255 do
  begin
    Legend[I].Kind := pkEmpty;
    Legend[I].Actor := '';
    Legend[I].Item := '';
    Legend[I].Flag := '';
    Legend[I].Ground := gdGrass;
  end;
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

function GroundWord(const S: string; out Ground: TGroundWord): Boolean;
begin
  Result := True;
  if CompareText(S, 'grass') = 0 then
    Ground := gdGrass
  else if CompareText(S, 'dirt') = 0 then
    Ground := gdDirt
  else
    Result := False;
end;

function ParsePlace(var Legend: TLegend; const Line: string; out Error: string): Boolean;
var
  S, Word, Actor, Item, Flag: string;
  Ch: Char;
  Kind: TPlaceKind;
  Ground: TGroundWord;
begin
  Result := False;
  Error := '';
  S := Trim(Line);
  if CompareText(NextWord(S), 'place') <> 0 then
  begin
    Error := 'place line must start with place';
    Exit;
  end;
  Word := NextWord(S);
  if Length(Word) <> 1 then
  begin
    Error := 'place needs one map character';
    Exit;
  end;
  Ch := Word[1];
  if EngineTile(Ch) then
  begin
    Error := 'place cannot replace an engine tile';
    Exit;
  end;
  if Legend[Ord(Ch)].Kind <> pkEmpty then
  begin
    Error := 'duplicate place ' + Ch;
    Exit;
  end;
  Word := NextWord(S);
  Actor := '';
  Item := '';
  Flag := '';
  Kind := pkEmpty;
  if CompareText(Word, 'actor') = 0 then
  begin
    Kind := pkActor;
    Actor := NextWord(S);
    if Actor = '' then
    begin
      Error := 'place actor needs a tag';
      Exit;
    end;
    Word := NextWord(S);
    if CompareText(Word, 'item') = 0 then
    begin
      Kind := pkBoth;
      Item := NextWord(S);
      if Item = '' then
      begin
        Error := 'place item needs a tag';
        Exit;
      end;
      Word := NextWord(S);
    end;
  end
  else if CompareText(Word, 'item') = 0 then
  begin
    Kind := pkItem;
    Item := NextWord(S);
    if Item = '' then
    begin
      Error := 'place item needs a tag';
      Exit;
    end;
    Word := NextWord(S);
  end
  else if CompareText(Word, 'barrier') = 0 then
  begin
    Kind := pkBarrier;
    Flag := NextWord(S);
    if (Flag = '') or (Pos(' ', Flag) > 0) then
    begin
      Error := 'place barrier needs a flag';
      Exit;
    end;
    Word := NextWord(S);
  end
  else
  begin
    Error := 'place needs actor, item, or barrier';
    Exit;
  end;
  Ground := gdGrass;
  if Word <> '' then
  begin
    if not GroundWord(Word, Ground) or (Trim(S) <> '') then
    begin
      Error := 'place ground must be grass or dirt';
      Exit;
    end;
  end
  else if Trim(S) <> '' then
  begin
    Error := 'place ground must be grass or dirt';
    Exit;
  end;
  Legend[Ord(Ch)].Kind := Kind;
  Legend[Ord(Ch)].Actor := Actor;
  Legend[Ord(Ch)].Item := Item;
  Legend[Ord(Ch)].Flag := Flag;
  Legend[Ord(Ch)].Ground := Ground;
  Result := True;
end;

procedure ClearBarriers(var Bars: TBarriers);
begin
  Bars.Count := 0;
end;

function AddBarrier(var Bars: TBarriers; X, Y: Integer; const Flag: string): Boolean;
begin
  Result := False;
  if Bars.Count >= MAX_BARRIERS then
    Exit;
  Bars.X[Bars.Count] := X;
  Bars.Y[Bars.Count] := Y;
  Bars.Flag[Bars.Count] := Flag;
  Inc(Bars.Count);
  Result := True;
end;

procedure ApplyBarriers(var AMap: TGameMap; const Bars: TBarriers; const AStory: TStory;
  GateID: Integer);
var
  I: Integer;
  Tile: TTile;
begin
  for I := 0 to Bars.Count - 1 do
  begin
    if HasFlag(AStory, Bars.Flag[I]) then
    begin
      Tile.TileID := 0;
      Tile.Blocking := False;
    end
    else
    begin
      Tile.TileID := GateID;
      Tile.Blocking := True;
    end;
    SetTile(AMap, 1, Bars.X[I], Bars.Y[I], Tile);
  end;
end;

end.
