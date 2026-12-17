unit Path;

{$mode objfpc}{$H+}

{ A* on the tile grid. Orthogonal steps cost 10, diagonal steps cost 14.
  A diagonal step is rejected when either side cell is closed, matching
  the corner rule used by movement. The start cell is always left, even
  when CanEnter rejects it (the mover is standing there). }

interface

uses
  Map;

const
  MAX_PATH = 1024;
  STEP_ORTHO = 10;
  STEP_DIAG = 14;

type
  TCanEnter = function(X, Y: Integer): Boolean;

  TPath = record
    Count: Integer;
    X, Y: array[0..MAX_PATH - 1] of Integer;
  end;

procedure ClearPath(var APath: TPath);
function FindPath(X0, Y0, X1, Y1: Integer; CanEnter: TCanEnter; var APath: TPath): Boolean;

implementation

const
  INF = 1000000000;
  MAX_CELLS = MAP_WIDTH * MAP_HEIGHT;
  DIR_X: array[0..7] of Integer = (1, -1, 0, 0, 1, 1, -1, -1);
  DIR_Y: array[0..7] of Integer = (0, 0, 1, -1, 1, -1, 1, -1);

var
  GScore: array[0..MAP_WIDTH - 1, 0..MAP_HEIGHT - 1] of Integer;
  ParentX, ParentY: array[0..MAP_WIDTH - 1, 0..MAP_HEIGHT - 1] of Integer;
  Closed, InOpen: array[0..MAP_WIDTH - 1, 0..MAP_HEIGHT - 1] of Boolean;
  OpenX, OpenY: array[0..MAX_CELLS - 1] of Integer;
  OpenCount: Integer;

procedure ClearPath(var APath: TPath);
begin
  APath.Count := 0;
end;

function Heuristic(X, Y, X1, Y1: Integer): Integer;
var
  DX, DY, Shorter: Integer;
begin
  DX := Abs(X1 - X);
  DY := Abs(Y1 - Y);
  if DX < DY then
    Shorter := DX
  else
    Shorter := DY;
  Result := STEP_DIAG * Shorter + STEP_ORTHO * (DX + DY - 2 * Shorter);
end;

function OpenCell(X, Y, X0, Y0: Integer; CanEnter: TCanEnter): Boolean;
begin
  if (X = X0) and (Y = Y0) then
    Exit(True);
  if not InMap(X, Y) then
    Exit(False);
  Result := CanEnter(X, Y);
end;

procedure ResetSearch;
var
  X, Y: Integer;
begin
  OpenCount := 0;
  for X := 0 to MAP_WIDTH - 1 do
    for Y := 0 to MAP_HEIGHT - 1 do
    begin
      GScore[X, Y] := INF;
      InOpen[X, Y] := False;
      Closed[X, Y] := False;
    end;
end;

procedure PushOpen(X, Y: Integer);
begin
  if InOpen[X, Y] then
    Exit;
  OpenX[OpenCount] := X;
  OpenY[OpenCount] := Y;
  Inc(OpenCount);
  InOpen[X, Y] := True;
end;

procedure PopBest(X1, Y1: Integer; out X, Y: Integer);
var
  I, Best, F, BestF, BestG, GX, GY: Integer;
begin
  Best := 0;
  BestG := GScore[OpenX[0], OpenY[0]];
  BestF := BestG + Heuristic(OpenX[0], OpenY[0], X1, Y1);
  for I := 1 to OpenCount - 1 do
  begin
    GX := OpenX[I];
    GY := OpenY[I];
    F := GScore[GX, GY] + Heuristic(GX, GY, X1, Y1);
    if (F < BestF) or ((F = BestF) and (GScore[GX, GY] > BestG)) then
    begin
      Best := I;
      BestF := F;
      BestG := GScore[GX, GY];
    end;
  end;
  X := OpenX[Best];
  Y := OpenY[Best];
  Dec(OpenCount);
  OpenX[Best] := OpenX[OpenCount];
  OpenY[Best] := OpenY[OpenCount];
  InOpen[X, Y] := False;
end;

function Reconstruct(X0, Y0, X1, Y1: Integer; var APath: TPath): Boolean;
var
  StackX, StackY: array[0..MAX_PATH - 1] of Integer;
  N, I, CX, CY, NX, NY: Integer;
begin
  Result := False;
  N := 0;
  CX := X1;
  CY := Y1;
  while (CX <> X0) or (CY <> Y0) do
  begin
    if N >= MAX_PATH then
      Exit;
    StackX[N] := CX;
    StackY[N] := CY;
    Inc(N);
    NX := ParentX[CX, CY];
    NY := ParentY[CX, CY];
    CX := NX;
    CY := NY;
  end;
  APath.Count := N;
  for I := 0 to N - 1 do
  begin
    APath.X[I] := StackX[N - 1 - I];
    APath.Y[I] := StackY[N - 1 - I];
  end;
  Result := True;
end;

function FindPath(X0, Y0, X1, Y1: Integer; CanEnter: TCanEnter; var APath: TPath): Boolean;
var
  CX, CY, NX, NY, D, Step, NG: Integer;
begin
  ClearPath(APath);
  Result := False;
  if not InMap(X0, Y0) or not InMap(X1, Y1) then
    Exit;
  if (X0 = X1) and (Y0 = Y1) then
    Exit(True);
  if not OpenCell(X1, Y1, X0, Y0, CanEnter) then
    Exit;

  ResetSearch;
  GScore[X0, Y0] := 0;
  PushOpen(X0, Y0);

  while OpenCount > 0 do
  begin
    PopBest(X1, Y1, CX, CY);
    if (CX = X1) and (CY = Y1) then
      Exit(Reconstruct(X0, Y0, X1, Y1, APath));
    Closed[CX, CY] := True;

    for D := 0 to 7 do
    begin
      NX := CX + DIR_X[D];
      NY := CY + DIR_Y[D];
      if not OpenCell(NX, NY, X0, Y0, CanEnter) then
        Continue;
      if Closed[NX, NY] then
        Continue;
      if (DIR_X[D] <> 0) and (DIR_Y[D] <> 0) then
        if (not OpenCell(CX + DIR_X[D], CY, X0, Y0, CanEnter)) or
           (not OpenCell(CX, CY + DIR_Y[D], X0, Y0, CanEnter)) then
          Continue;
      if (DIR_X[D] <> 0) and (DIR_Y[D] <> 0) then
        Step := STEP_DIAG
      else
        Step := STEP_ORTHO;
      NG := GScore[CX, CY] + Step;
      if NG < GScore[NX, NY] then
      begin
        GScore[NX, NY] := NG;
        ParentX[NX, NY] := CX;
        ParentY[NX, NY] := CY;
        PushOpen(NX, NY);
      end;
    end;
  end;
end;

end.
