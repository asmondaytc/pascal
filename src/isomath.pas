unit IsoMath;

{$mode objfpc}{$H+}

{ Isometric tile math. World (0,0) is the top corner of the origin tile.
  +X runs down-right on screen, +Y runs down-left. The functions stay pure:
  pass the camera offset in, they do not keep view state. }

interface

const
  TILE_WIDTH  = 64;
  TILE_HEIGHT = 32;

type
  { Screen or tile point. Named apart from Types.TPoint so a later UI unit
    can use the RTL point type without a clash. }
  TIsoPoint = record
    X, Y: Integer;
  end;

  TDiamond = record
    Top, Right, Bottom, Left: TIsoPoint;
  end;

function WorldToScreen(WorldX, WorldY, CameraX, CameraY: Integer): TIsoPoint;
function ScreenToWorld(ScreenX, ScreenY, CameraX, CameraY: Integer): TIsoPoint;
function DiamondAt(TopX, TopY: Integer): TDiamond;

{ Painter's key. Smaller keys are farther from the camera and draw first.
  Equal keys break ties by increasing WorldX (the right-hand tile draws later). }
function DepthKey(WorldX, WorldY: Integer): Integer;
function InFront(Ax, Ay, Bx, By: Integer): Boolean;

implementation

uses
  Math;

function WorldToScreen(WorldX, WorldY, CameraX, CameraY: Integer): TIsoPoint;
begin
  Result.X := (WorldX - WorldY) * (TILE_WIDTH div 2) - CameraX;
  Result.Y := (WorldX + WorldY) * (TILE_HEIGHT div 2) - CameraY;
end;

function ScreenToWorld(ScreenX, ScreenY, CameraX, CameraY: Integer): TIsoPoint;
var
  AdjX, AdjY: Double;
begin
  { Inverse of WorldToScreen. Floor the real tile coordinates.
    Truncating each axis with div before the average maps interior points
    onto the wrong tile: screen (20,28) is inside (1,0), and the div form
    returns (0,0). }
  AdjX := (ScreenX + CameraX) / (TILE_WIDTH div 2);
  AdjY := (ScreenY + CameraY) / (TILE_HEIGHT div 2);
  Result.X := Integer(Floor((AdjX + AdjY) / 2));
  Result.Y := Integer(Floor((AdjY - AdjX) / 2));
end;

function DiamondAt(TopX, TopY: Integer): TDiamond;
var
  HalfW, HalfH: Integer;
begin
  HalfW := TILE_WIDTH div 2;
  HalfH := TILE_HEIGHT div 2;
  Result.Top.X := TopX;
  Result.Top.Y := TopY;
  Result.Right.X := TopX + HalfW;
  Result.Right.Y := TopY + HalfH;
  Result.Bottom.X := TopX;
  Result.Bottom.Y := TopY + TILE_HEIGHT;
  Result.Left.X := TopX - HalfW;
  Result.Left.Y := TopY + HalfH;
end;

function DepthKey(WorldX, WorldY: Integer): Integer;
begin
  Result := WorldX + WorldY;
end;

function InFront(Ax, Ay, Bx, By: Integer): Boolean;
begin
  if DepthKey(Ax, Ay) <> DepthKey(Bx, By) then
    Result := DepthKey(Ax, Ay) > DepthKey(Bx, By)
  else
    Result := Ax > Bx;
end;

end.
