unit Map;

{$mode objfpc}{$H+}

{ Fixed-size layered tile store. Layer 0 is ground, layer 1 is objects.
  Out-of-range reads are solid, so a mover can ask IsBlocked without a
  separate bounds test. }

interface

const
  MAP_WIDTH  = 64;
  MAP_HEIGHT = 64;
  MAX_LAYERS = 2;

type
  TTile = record
    TileID: Integer;
    Blocking: Boolean;
  end;

  TMapLayer = array[0..MAP_WIDTH - 1, 0..MAP_HEIGHT - 1] of TTile;

  TGameMap = record
    Layers: array[0..MAX_LAYERS - 1] of TMapLayer;
  end;

procedure ClearMap(var AMap: TGameMap);
function GetTile(const AMap: TGameMap; Layer, X, Y: Integer): TTile;
procedure SetTile(var AMap: TGameMap; Layer, X, Y: Integer; const ATile: TTile);
function IsBlocked(const AMap: TGameMap; X, Y: Integer): Boolean;
function InMap(X, Y: Integer): Boolean;

implementation

function InMap(X, Y: Integer): Boolean;
begin
  Result := (X >= 0) and (X < MAP_WIDTH) and (Y >= 0) and (Y < MAP_HEIGHT);
end;

procedure ClearMap(var AMap: TGameMap);
var
  L, X, Y: Integer;
begin
  for L := 0 to MAX_LAYERS - 1 do
    for X := 0 to MAP_WIDTH - 1 do
      for Y := 0 to MAP_HEIGHT - 1 do
      begin
        AMap.Layers[L][X][Y].TileID := 0;
        AMap.Layers[L][X][Y].Blocking := False;
      end;
end;

function GetTile(const AMap: TGameMap; Layer, X, Y: Integer): TTile;
begin
  if (Layer >= 0) and (Layer < MAX_LAYERS) and InMap(X, Y) then
    Result := AMap.Layers[Layer][X][Y]
  else
  begin
    Result.TileID := -1;
    Result.Blocking := True;
  end;
end;

procedure SetTile(var AMap: TGameMap; Layer, X, Y: Integer; const ATile: TTile);
begin
  if (Layer >= 0) and (Layer < MAX_LAYERS) and InMap(X, Y) then
    AMap.Layers[Layer][X][Y] := ATile;
end;

function IsBlocked(const AMap: TGameMap; X, Y: Integer): Boolean;
var
  L: Integer;
begin
  Result := False;
  for L := 0 to MAX_LAYERS - 1 do
    if GetTile(AMap, L, X, Y).Blocking then
      Exit(True);
end;

end.
