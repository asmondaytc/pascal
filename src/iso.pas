program iso;

{$mode objfpc}{$H+}

{ Isometric CRPG loop.

  Build:  make
  Test:   make test
  Run:    make run

  Click a tile to walk there (A*). Arrows or WASD step one tile.
  E talks to a neighbor or strikes an enemy. I opens the bag, C the sheet.
  F5 writes save.txt. F9 reads it back. Esc closes a panel, then quits.

  IsoMath, Map, Entity, Path, Items, Talk, Resolve, Story, Save, Actors, and Place do not call SDL. }

uses
  SysUtils, Math, ctypes, sdl2, sdl2_ttf, IsoMath, Map, Entity, Path, Items, Talk, Resolve,
  Story, Save, Actors, Place;

const
  WINDOW_W = 960;
  WINDOW_H = 540;
  WALL_RISE = 48;
  TREE_RISE = 70;
  ACTOR_RISE = 26;
  STEP_MS = 140;

  GROUND_GRASS = 1;
  GROUND_DIRT  = 2;
  GROUND_WATER = 3;
  OBJ_WALL = 1;
  OBJ_TREE = 2;
  OBJ_GATE = 3;

  SAVE_FILE = 'save.txt';

  DIR_X: array[0..7] of Integer = (1, -1, 0, 0, 1, 1, -1, -1);
  DIR_Y: array[0..7] of Integer = (0, 0, 1, -1, 1, -1, 1, -1);

type
  TPanel = (pnNone, pnTalk, pnBag, pnSheet);

var
  GameMap: TGameMap;
  Entities: TEntityList;
  Catalog: TCatalog;
  Book: TBook;
  Bag: TInventory;
  WeaponID, ArmorID: Integer;
  GameStory: TStory;
  WorldFile: string;
  Cast: TCast;
  Legend: TLegend;
  Bars: TBarriers;
  MovePath: TPath;
  MoveCursor: Integer;
  NextStep: cuint32;
  PendingActive: Boolean;
  PendingX, PendingY: Integer;
  Panel: TPanel;
  TalkNode, TalkChoice, BagCursor: Integer;
  LogText: string;
  LogFrames: Integer;
  MouseX, MouseY: Integer;
  HoverX, HoverY: Integer;
  HoverValid: Boolean;
  QuitGame: Boolean;
  Font: PTTF_Font;

function RGBA(R, G, B, A: Byte): TSDL_Color;
begin
  Result.r := R;
  Result.g := G;
  Result.b := B;
  Result.a := A;
end;

procedure Fail(const Msg: string);
begin
  Writeln(StdErr, Msg);
  Halt(1);
end;

procedure FailSDL(const Msg: string);
begin
  Writeln(StdErr, Msg, ': ', SDL_GetError);
  Halt(1);
end;

procedure Say(const Msg: string);
begin
  LogText := Msg;
  LogFrames := 240;
end;

function FindData(const Name: string): string;
var
  Base, Candidate: string;
begin
  if FileExists('data/' + Name) then
    Exit('data/' + Name);
  Base := ExtractFilePath(ParamStr(0));
  Candidate := Base + '../data/' + Name;
  if FileExists(Candidate) then
    Exit(Candidate);
  Candidate := Base + 'data/' + Name;
  if FileExists(Candidate) then
    Exit(Candidate);
  Result := 'data/' + Name;
end;

function FindFont: string;
const
  Candidates: array[0..2] of string = (
    '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
    '/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansCondensed.ttf'
  );
var
  I: Integer;
begin
  for I := 0 to High(Candidates) do
    if FileExists(Candidates[I]) then
      Exit(Candidates[I]);
  Result := Candidates[0];
end;

function PlayerIndex: Integer;
begin
  Result := FindPlayer(Entities);
end;

function Dead: Boolean;
var
  P: Integer;
begin
  P := PlayerIndex;
  Result := (P < 0) or (Entities.Items[P].HP <= 0);
end;

function AttackOf(Index: Integer): Integer;
begin
  Result := Entities.Items[Index].Attack;
  if (Index = PlayerIndex) and (WeaponID > 0) then
    Inc(Result, DefOf(Catalog, WeaponID).Power);
  if Result < 1 then
    Result := 1;
end;

function ArmorOf: Integer;
begin
  if ArmorID > 0 then
    Result := DefOf(Catalog, ArmorID).Power
  else
    Result := 0;
end;

function Carrying(ID: Integer): Boolean;
begin
  Result := HasItem(Bag, ID, 1) or (WeaponID = ID) or (ArmorID = ID);
end;

procedure PutGround(X, Y, ID: Integer; Blocking: Boolean);
var
  Tile: TTile;
begin
  Tile.TileID := ID;
  Tile.Blocking := Blocking;
  SetTile(GameMap, 0, X, Y, Tile);
end;

procedure PutObject(X, Y, ID: Integer);
var
  Tile: TTile;
begin
  Tile.TileID := ID;
  Tile.Blocking := True;
  SetTile(GameMap, 1, X, Y, Tile);
end;

procedure TouchWorld;
begin
  ApplyBarriers(GameMap, Bars, GameStory, OBJ_GATE);
end;

procedure SpawnItem(X, Y, ID: Integer);
var
  I: Integer;
begin
  I := AddEntity(Entities, etItem, X, Y, ID);
  if I >= 0 then
  begin
    Entities.Items[I].ItemID := ID;
    Entities.Items[I].Name := DefOf(Catalog, ID).Name;
    Entities.Items[I].Tag := DefOf(Catalog, ID).Tag;
  end;
end;

procedure SpawnActor(X, Y: Integer; const Tag: string);
var
  N, I: Integer;
begin
  N := FindActor(Cast, Tag);
  if N < 0 then
    Fail('Unknown actor tag "' + Tag + '"');
  I := AddEntity(Entities, etNPC, X, Y, Cast.Defs[N].Sprite);
  if I < 0 then
    Exit;
  Entities.Items[I].Name := Cast.Defs[N].Name;
  Entities.Items[I].Tag := Cast.Defs[N].Tag;
  Entities.Items[I].TalkID := Cast.Defs[N].Talk;
  Entities.Items[I].HP := Cast.Defs[N].HP;
  Entities.Items[I].MaxHP := Cast.Defs[N].HP;
  Entities.Items[I].Attack := Cast.Defs[N].Attack;
  Entities.Items[I].Hostile := Cast.Defs[N].Hostile;
end;

procedure PlaceCell(X, Y: Integer; Ch: Char; const FileName: string);
var
  Spot: TPlace;
  Ground, ID: Integer;
begin
  Spot := Legend[Ord(Ch)];
  if Spot.Kind = pkEmpty then
    Fail('Unknown map character "' + Ch + '" in ' + FileName);
  if Spot.Ground = gdDirt then
    Ground := GROUND_DIRT
  else
    Ground := GROUND_GRASS;
  PutGround(X, Y, Ground, False);
  if (Spot.Kind = pkActor) or (Spot.Kind = pkBoth) then
    SpawnActor(X, Y, Spot.Actor);
  if (Spot.Kind = pkItem) or (Spot.Kind = pkBoth) then
  begin
    ID := FindItem(Catalog, Spot.Item);
    if ID = 0 then
      Fail('Unknown item tag "' + Spot.Item + '" in ' + FileName);
    SpawnItem(X, Y, ID);
  end;
  if Spot.Kind = pkBarrier then
    if not AddBarrier(Bars, X, Y, Spot.Flag) then
      Fail('Too many barrier tiles in ' + FileName);
end;

procedure LoadWorld(const FileName: string);
var
  F: Text;
  Line, Error: string;
  Row, Col, X, I, Who: Integer;
  Ch: Char;
  SawPlayer: Boolean;
begin
  ClearMap(GameMap);
  ClearEntities(Entities);
  ClearLegend(Legend);
  ClearBarriers(Bars);
  SawPlayer := False;
  Who := FindActor(Cast, 'player');
  if Who < 0 then
    Fail('actors file has no player');
  Assign(F, FileName);
  try
    Reset(F);
  except
    on E: Exception do
      Fail('Could not open ' + FileName + ': ' + E.Message);
  end;
  try
    Row := 0;
    while not Eof(F) and (Row < MAP_HEIGHT) do
    begin
      ReadLn(F, Line);
      if (Length(Line) = 0) or (Line[1] = ';') then
        Continue;
      if CompareText(Copy(Trim(Line), 1, 6), 'place ') = 0 then
      begin
        if not ParsePlace(Legend, Line, Error) then
          Fail(FileName + ': ' + Error);
        Continue;
      end;
      for Col := 1 to Length(Line) do
      begin
        if Col > MAP_WIDTH then
          Break;
        X := Col - 1;
        Ch := Line[Col];
        case Ch of
          '.':
            PutGround(X, Row, GROUND_GRASS, False);
          ',':
            PutGround(X, Row, GROUND_DIRT, False);
          '~':
            PutGround(X, Row, GROUND_WATER, True);
          '#':
            begin
              PutGround(X, Row, GROUND_GRASS, False);
              PutObject(X, Row, OBJ_WALL);
            end;
          'T':
            begin
              PutGround(X, Row, GROUND_GRASS, False);
              PutObject(X, Row, OBJ_TREE);
            end;
          '@':
            begin
              PutGround(X, Row, GROUND_GRASS, False);
              if not SawPlayer then
              begin
                I := AddEntity(Entities, etPlayer, X, Row, SPRITE_PERSON);
                if I >= 0 then
                begin
                  Entities.Items[I].Name := Cast.Defs[Who].Name;
                  Entities.Items[I].Tag := 'player';
                  Entities.Items[I].HP := Cast.Defs[Who].HP;
                  Entities.Items[I].MaxHP := Cast.Defs[Who].HP;
                  Entities.Items[I].Attack := Cast.Defs[Who].Attack;
                end;
                SawPlayer := True;
              end;
            end;
          ' ':
            ;
          else
            PlaceCell(X, Row, Ch, FileName);
        end;
      end;
      Inc(Row);
    end;
  finally
    Close(F);
  end;
  if not SawPlayer then
    Fail(FileName + ' has no @ player start');
  TouchWorld;
end;

function Walkable(X, Y: Integer): Boolean;
var
  Ground: TTile;
begin
  Ground := GetTile(GameMap, 0, X, Y);
  Result := (Ground.TileID > 0) and not IsBlocked(GameMap, X, Y);
end;

function ActorAt(X, Y: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Entities.Count - 1 do
    if Entities.Items[I].Active and (Entities.Items[I].Kind <> etItem) and
       (Entities.Items[I].WorldX = X) and (Entities.Items[I].WorldY = Y) then
      Exit(True);
end;

function CanEnter(X, Y: Integer): Boolean;
begin
  Result := Walkable(X, Y) and not ActorAt(X, Y);
end;

function Adjacent(AX, AY, BX, BY: Integer): Boolean;
begin
  Result := (Max(Abs(AX - BX), Abs(AY - BY)) = 1);
end;

procedure CollectAt(X, Y: Integer);
var
  I, ID: Integer;
  Def: TItemDef;
  Msg, Note: string;
begin
  for I := 0 to Entities.Count - 1 do
    if Entities.Items[I].Active and (Entities.Items[I].Kind = etItem) and
       (Entities.Items[I].WorldX = X) and (Entities.Items[I].WorldY = Y) then
    begin
      ID := Entities.Items[I].ItemID;
      if not GiveItem(Bag, ID, 1) then
      begin
        Say('Your bag is full.');
        Continue;
      end;
      if Entities.Items[I].Tag <> '' then
        SetFlag(GameStory, 'item.' + Entities.Items[I].Tag);
      RemoveEntity(Entities, I);
      Def := DefOf(Catalog, ID);
      if (Def.Kind = ikWeapon) and (WeaponID = 0) then
      begin
        TakeItem(Bag, ID, 1);
        WeaponID := ID;
        Msg := 'You equip the ' + Def.Name + '.';
      end
      else if (Def.Kind = ikArmor) and (ArmorID = 0) then
      begin
        TakeItem(Bag, ID, 1);
        ArmorID := ID;
        Msg := 'You equip the ' + Def.Name + '.';
      end
      else
        Msg := 'You pick up the ' + Def.Name + '.';
      if Advance(GameStory, Bag, WeaponID, ArmorID, Note) then
        Msg := Msg + ' ' + Note;
      Say(Msg);
      TouchWorld;
    end;
end;

procedure TryMove(DX, DY: Integer);
var
  P, X, Y, NX, NY: Integer;
begin
  if Dead or ((DX = 0) and (DY = 0)) then
    Exit;
  P := PlayerIndex;
  X := Entities.Items[P].WorldX;
  Y := Entities.Items[P].WorldY;
  NX := X + DX;
  NY := Y + DY;
  if (Abs(DX) > 1) or (Abs(DY) > 1) then
    Exit;
  if (DX <> 0) and (DY <> 0) then
    if (not Walkable(X + DX, Y)) or (not Walkable(X, Y + DY)) then
      Exit;
  if not Walkable(NX, NY) or ActorAt(NX, NY) then
    Exit;
  Entities.Items[P].WorldX := NX;
  Entities.Items[P].WorldY := NY;
  CollectAt(NX, NY);
end;

procedure StopWalking;
begin
  ClearPath(MovePath);
  MoveCursor := 0;
  PendingActive := False;
end;

function BlowFrom(Power: Integer; Degree: TDegree): Integer;
var
  Extra: Integer;
begin
  if Power < 1 then
    Power := 1;
  case Degree of
    dgCriticalSuccess:
      begin
        Extra := Power div 2;
        if Extra < 1 then
          Extra := 1;
        Result := Power + Extra;
      end;
    dgSolidSuccess:
      Result := Power;
    dgSuccess:
      begin
        Result := Power div 2;
        if Result < 1 then
          Result := 1;
      end;
    dgNarrowSuccess:
      Result := 1;
  else
    Result := 0;
  end;
end;

function BlowName(Degree: TDegree): string;
begin
  case Degree of
    dgCriticalSuccess: Result := 'Critical hit';
    dgSolidSuccess: Result := 'Solid hit';
    dgSuccess: Result := 'Hit';
    dgNarrowSuccess: Result := 'Narrow hit';
  else
    Result := 'Miss';
  end;
end;

function Pct(P: Double): string;
begin
  Result := IntToStr(Round(P * 100));
end;

{ Two opposed checks. The swing uses Attack plus the weapon. The reply uses
  the foe's Attack against the player's Attack without the weapon, so a knife
  does not also parry. Armor is a raw world factor on that reply: it raises
  the difficulty and is not subtracted from the blow again. }
procedure Fight(Index: Integer);
var
  P, Dmg: Integer;
  Name, Msg: string;
  Swing, Counter: TResult;
  None, Armor: TFactors;
  Note: string;
begin
  P := PlayerIndex;
  if (P < 0) or (Index < 0) or not Entities.Items[Index].Active then
    Exit;
  Name := Entities.Items[Index].Name;
  ClearFactors(None);
  Swing := RollOpposed(AttackOf(P), Entities.Items[Index].Attack, None, 0);
  if Swing.Success then
  begin
    Dmg := BlowFrom(AttackOf(P), Swing.Degree);
    Entities.Items[Index].HP := Entities.Items[Index].HP - Dmg;
    Msg := BlowName(Swing.Degree) + ' on ' + Name + ' for ' + IntToStr(Dmg) +
      '. (' + Pct(Swing.Probability) + '%)';
    if Entities.Items[Index].HP <= 0 then
    begin
      Entities.Items[Index].HP := 0;
      if Entities.Items[Index].Tag <> '' then
        SetFlag(GameStory, 'npc.' + Entities.Items[Index].Tag);
      RemoveEntity(Entities, Index);
      Msg := Msg + ' ' + Name + ' falls.';
      if Advance(GameStory, Bag, WeaponID, ArmorID, Note) then
        Msg := Msg + ' ' + Note;
      Say(Msg);
      TouchWorld;
      Exit;
    end;
  end
  else
    Msg := 'Miss against ' + Name + '. (' + Pct(Swing.Probability) + '%)';

  ClearFactors(Armor);
  if ArmorOf > 0 then
    AddValueFactor(Armor, fsWorld, ArmorOf, 'armor');
  Counter := RollOpposed(Entities.Items[Index].Attack, Entities.Items[P].Attack, Armor, 0);
  if Counter.Success then
  begin
    Dmg := BlowFrom(Entities.Items[Index].Attack, Counter.Degree);
    Entities.Items[P].HP := Entities.Items[P].HP - Dmg;
    Msg := Msg + ' ' + Name + ': ' + BlowName(Counter.Degree) + ' for ' +
      IntToStr(Dmg) + '. (' + Pct(Counter.Probability) + '%)';
    if Entities.Items[P].HP <= 0 then
    begin
      Entities.Items[P].HP := 0;
      StopWalking;
      Msg := Msg + ' You fall.';
    end;
  end
  else
    Msg := Msg + ' ' + Name + ': Miss. (' + Pct(Counter.Probability) + '%)';
  Say(Msg);
end;

function ChoiceShown(const Choice: TChoice): Boolean;
begin
  Result := ((Choice.NeedItem = 0) or Carrying(Choice.NeedItem)) and
    ((Choice.NeedFlag = '') or HasFlag(GameStory, Choice.NeedFlag));
end;

function ShownCount(Node: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  if (Node < 0) or (Node >= Book.Count) then
    Exit;
  for I := 0 to Book.Nodes[Node].ChoiceCount - 1 do
    if ChoiceShown(Book.Nodes[Node].Choices[I]) then
      Inc(Result);
end;

function VisibleChoice(Node, Nth: Integer): Integer;
var
  I, Seen: Integer;
begin
  Result := -1;
  Seen := 0;
  for I := 0 to Book.Nodes[Node].ChoiceCount - 1 do
    if ChoiceShown(Book.Nodes[Node].Choices[I]) then
    begin
      if Seen = Nth then
        Exit(I);
      Inc(Seen);
    end;
end;

procedure EnterNode(N: Integer);
var
  Note: string;
begin
  if (N < 0) or (N >= Book.Count) then
    Exit;
  SetFlag(GameStory, 'talk.' + Book.Nodes[N].ID);
  if Advance(GameStory, Bag, WeaponID, ArmorID, Note) then
    Say(Note);
  TouchWorld;
end;

procedure OpenTalk(Index: Integer);
var
  N: Integer;
begin
  N := FindNode(Book, Entities.Items[Index].TalkID);
  if N < 0 then
  begin
    Say(Entities.Items[Index].Name + ' has nothing to say.');
    Exit;
  end;
  TalkNode := N;
  TalkChoice := 0;
  Panel := pnTalk;
  StopWalking;
  EnterNode(N);
end;

procedure ActivateChoice(Nth: Integer);
var
  CI, Next: Integer;
  NextID: string;
begin
  if ShownCount(TalkNode) = 0 then
  begin
    Panel := pnNone;
    Exit;
  end;
  CI := VisibleChoice(TalkNode, Nth);
  if CI < 0 then
    Exit;
  NextID := Book.Nodes[TalkNode].Choices[CI].NextID;
  if (NextID = '') or (NextID = 'end') then
  begin
    Panel := pnNone;
    Exit;
  end;
  Next := FindNode(Book, NextID);
  if Next < 0 then
    Panel := pnNone
  else
  begin
    TalkNode := Next;
    TalkChoice := 0;
    EnterNode(Next);
  end;
end;

procedure Arrive;
var
  I, P: Integer;
begin
  if not PendingActive then
    Exit;
  PendingActive := False;
  P := PlayerIndex;
  if P < 0 then
    Exit;
  for I := 0 to Entities.Count - 1 do
    if Entities.Items[I].Active and (Entities.Items[I].Kind <> etItem) and
       (Entities.Items[I].WorldX = PendingX) and
       (Entities.Items[I].WorldY = PendingY) and
       Adjacent(Entities.Items[P].WorldX, Entities.Items[P].WorldY, PendingX, PendingY) then
    begin
      if Entities.Items[I].Hostile then
        Fight(I)
      else
        OpenTalk(I);
      Exit;
    end;
end;

function BestStand(TX, TY, FromX, FromY: Integer; out SX, SY: Integer): Boolean;
var
  D, X, Y, Dist, Best: Integer;
begin
  Result := False;
  Best := 9999;
  SX := FromX;
  SY := FromY;
  for D := 0 to 7 do
  begin
    X := TX + DIR_X[D];
    Y := TY + DIR_Y[D];
    if not Walkable(X, Y) then
      Continue;
    if ActorAt(X, Y) and ((X <> FromX) or (Y <> FromY)) then
      Continue;
    Dist := Abs(X - FromX) + Abs(Y - FromY);
    if Dist < Best then
    begin
      Best := Dist;
      SX := X;
      SY := Y;
      Result := True;
    end;
  end;
end;

procedure BeginMoveTo(TX, TY: Integer);
var
  P, I, SX, SY, Actor: Integer;
begin
  StopWalking;
  if Dead or (Panel <> pnNone) then
    Exit;
  P := PlayerIndex;
  if (TX = Entities.Items[P].WorldX) and (TY = Entities.Items[P].WorldY) then
    Exit;

  Actor := -1;
  for I := 0 to Entities.Count - 1 do
    if Entities.Items[I].Active and (Entities.Items[I].Kind <> etItem) and
       (I <> P) and (Entities.Items[I].WorldX = TX) and
       (Entities.Items[I].WorldY = TY) then
      Actor := I;

  if Actor >= 0 then
  begin
    if not BestStand(TX, TY, Entities.Items[P].WorldX, Entities.Items[P].WorldY, SX, SY) then
    begin
      Say('No way there.');
      Exit;
    end;
    PendingActive := True;
    PendingX := TX;
    PendingY := TY;
    if (SX = Entities.Items[P].WorldX) and (SY = Entities.Items[P].WorldY) then
    begin
      Arrive;
      Exit;
    end;
  end
  else
  begin
    if not Walkable(TX, TY) then
    begin
      Say('No way there.');
      Exit;
    end;
    SX := TX;
    SY := TY;
  end;

  if not FindPath(Entities.Items[P].WorldX, Entities.Items[P].WorldY, SX, SY,
    @CanEnter, MovePath) then
  begin
    StopWalking;
    Say('No way there.');
    Exit;
  end;
  MoveCursor := 0;
  NextStep := 0;
end;

procedure AdvancePath;
var
  P, DX, DY: Integer;
  Now: cuint32;
begin
  if Dead or (MoveCursor >= MovePath.Count) then
  begin
    if MoveCursor >= MovePath.Count then
      Arrive;
    Exit;
  end;
  Now := SDL_GetTicks;
  if (NextStep <> 0) and (Now < NextStep) then
    Exit;
  P := PlayerIndex;
  DX := MovePath.X[MoveCursor] - Entities.Items[P].WorldX;
  DY := MovePath.Y[MoveCursor] - Entities.Items[P].WorldY;
  TryMove(DX, DY);
  if (Entities.Items[P].WorldX = MovePath.X[MoveCursor]) and
     (Entities.Items[P].WorldY = MovePath.Y[MoveCursor]) then
    Inc(MoveCursor)
  else
    StopWalking;
  NextStep := Now + STEP_MS;
  if MoveCursor >= MovePath.Count then
    Arrive;
end;

procedure Interact;
var
  P, I, Best, BestD, D: Integer;
  OnHover: Boolean;
begin
  if Dead or (Panel <> pnNone) then
    Exit;
  P := PlayerIndex;
  Best := -1;
  BestD := 999;
  for I := 0 to Entities.Count - 1 do
    if Entities.Items[I].Active and (I <> P) and (Entities.Items[I].Kind <> etItem) and
       Adjacent(Entities.Items[P].WorldX, Entities.Items[P].WorldY,
         Entities.Items[I].WorldX, Entities.Items[I].WorldY) then
    begin
      OnHover := HoverValid and (Entities.Items[I].WorldX = HoverX) and
        (Entities.Items[I].WorldY = HoverY);
      D := Abs(Entities.Items[I].WorldX - Entities.Items[P].WorldX) +
        Abs(Entities.Items[I].WorldY - Entities.Items[P].WorldY);
      if OnHover then
        D := -1;
      if D < BestD then
      begin
        BestD := D;
        Best := I;
      end;
    end;
  if Best < 0 then
    Say('Nothing nearby.')
  else if Entities.Items[Best].Hostile then
    Fight(Best)
  else
    OpenTalk(Best);
end;

function SlotByOrder(Nth: Integer): Integer;
var
  I, Seen: Integer;
begin
  Result := -1;
  Seen := 0;
  for I := 0 to MAX_SLOTS - 1 do
    if Bag.Slots[I].ID <> 0 then
    begin
      if Seen = Nth then
        Exit(I);
      Inc(Seen);
    end;
end;

procedure UseBagSlot;
var
  Slot, ID, P: Integer;
  Def: TItemDef;
begin
  Slot := SlotByOrder(BagCursor);
  if Slot < 0 then
    Exit;
  ID := Bag.Slots[Slot].ID;
  Def := DefOf(Catalog, ID);
  P := PlayerIndex;
  case Def.Kind of
    ikConsumable:
      begin
        if not TakeItem(Bag, ID, 1) then
          Exit;
        Entities.Items[P].HP := Entities.Items[P].HP + Def.Power;
        if Entities.Items[P].HP > Entities.Items[P].MaxHP then
          Entities.Items[P].HP := Entities.Items[P].MaxHP;
        Say('You eat the ' + Def.Name + '.');
      end;
    ikWeapon:
      begin
        TakeItem(Bag, ID, 1);
        if WeaponID <> 0 then
          GiveItem(Bag, WeaponID, 1);
        WeaponID := ID;
        Say('You equip the ' + Def.Name + '.');
      end;
    ikArmor:
      begin
        TakeItem(Bag, ID, 1);
        if ArmorID <> 0 then
          GiveItem(Bag, ArmorID, 1);
        ArmorID := ID;
        Say('You equip the ' + Def.Name + '.');
      end;
    else
      Say('The ' + Def.Name + ' is not used that way.');
  end;
  if BagCursor >= FilledSlots(Bag) then
    BagCursor := Max(0, FilledSlots(Bag) - 1);
end;

procedure ManualMove(DX, DY: Integer);
begin
  if Panel <> pnNone then
    Exit;
  StopWalking;
  TryMove(DX, DY);
end;

procedure HandleTalkKey(Code: TSDL_ScanCode);
var
  N: Integer;
begin
  N := ShownCount(TalkNode);
  case Code of
    SDL_SCANCODE_UP:
      if TalkChoice > 0 then
        Dec(TalkChoice);
    SDL_SCANCODE_DOWN:
      if (N > 0) and (TalkChoice < N - 1) then
        Inc(TalkChoice);
    SDL_SCANCODE_RETURN, SDL_SCANCODE_SPACE:
      ActivateChoice(TalkChoice);
    SDL_SCANCODE_1..SDL_SCANCODE_4:
      ActivateChoice(Integer(Code) - Integer(SDL_SCANCODE_1));
    else
      ;
  end;
end;

procedure HandleBagKey(Code: TSDL_ScanCode);
var
  N: Integer;
begin
  N := FilledSlots(Bag);
  case Code of
    SDL_SCANCODE_UP:
      if BagCursor > 0 then
        Dec(BagCursor);
    SDL_SCANCODE_DOWN:
      if (N > 0) and (BagCursor < N - 1) then
        Inc(BagCursor);
    SDL_SCANCODE_RETURN, SDL_SCANCODE_SPACE:
      UseBagSlot;
    else
      ;
  end;
end;

procedure SaveGame;
var
  P: Integer;
  Error: string;
begin
  if Dead then
  begin
    Say('You cannot save.');
    Exit;
  end;
  P := PlayerIndex;
  if P < 0 then
    Exit;
  if WriteSave(SAVE_FILE, Entities.Items[P].WorldX, Entities.Items[P].WorldY,
    Entities.Items[P].HP, Entities.Items[P].MaxHP, Entities.Items[P].Attack,
    WeaponID, ArmorID, Bag, GameStory, Error) then
    Say('Saved.')
  else
    Say(Error);
end;

procedure LoadGame;
var
  Temp: TStory;
  NextBag: TInventory;
  Error: string;
  X, Y, HP, MaxHP, Atk, Wid, Aid, P: Integer;
begin
  Temp := GameStory;
  if not ReadSave(SAVE_FILE, Temp, X, Y, HP, MaxHP, Atk, Wid, Aid, NextBag, Error) then
  begin
    Say(Error);
    Exit;
  end;
  if not InMap(X, Y) then
  begin
    Say('That save is off the map.');
    Exit;
  end;
  LoadWorld(WorldFile);
  GameStory := Temp;
  Bag := NextBag;
  WeaponID := Wid;
  ArmorID := Aid;
  ApplyFlags(Entities, GameStory);
  P := PlayerIndex;
  if P < 0 then
  begin
    Say('The map has no player.');
    Exit;
  end;
  Entities.Items[P].WorldX := X;
  Entities.Items[P].WorldY := Y;
  Entities.Items[P].HP := HP;
  Entities.Items[P].MaxHP := MaxHP;
  Entities.Items[P].Attack := Atk;
  StopWalking;
  Panel := pnNone;
  TouchWorld;
  Say('Loaded.');
end;

procedure HandleKey(Code: TSDL_ScanCode);
begin
  if Code = SDL_SCANCODE_Q then
  begin
    QuitGame := True;
    Exit;
  end;
  if Code = SDL_SCANCODE_F5 then
  begin
    SaveGame;
    Exit;
  end;
  if Code = SDL_SCANCODE_F9 then
  begin
    LoadGame;
    Exit;
  end;
  if Code = SDL_SCANCODE_ESCAPE then
  begin
    if Panel <> pnNone then
      Panel := pnNone
    else
      QuitGame := True;
    Exit;
  end;
  if Dead then
    Exit;
  if Panel = pnTalk then
  begin
    HandleTalkKey(Code);
    Exit;
  end;
  if Panel = pnBag then
  begin
    if (Code = SDL_SCANCODE_I) or (Code = SDL_SCANCODE_TAB) then
      Panel := pnNone
    else
      HandleBagKey(Code);
    Exit;
  end;
  if Panel = pnSheet then
  begin
    if Code = SDL_SCANCODE_C then
      Panel := pnNone;
    Exit;
  end;

  case Code of
    SDL_SCANCODE_UP, SDL_SCANCODE_W:
      ManualMove(0, -1);
    SDL_SCANCODE_DOWN, SDL_SCANCODE_S:
      ManualMove(0, 1);
    SDL_SCANCODE_LEFT, SDL_SCANCODE_A:
      ManualMove(-1, 0);
    SDL_SCANCODE_RIGHT, SDL_SCANCODE_D:
      ManualMove(1, 0);
    SDL_SCANCODE_E, SDL_SCANCODE_F:
      Interact;
    SDL_SCANCODE_I, SDL_SCANCODE_TAB:
      begin
        Panel := pnBag;
        BagCursor := 0;
      end;
    SDL_SCANCODE_C:
      Panel := pnSheet;
    else
      ;
  end;
end;

procedure CameraOf(out CamX, CamY: Integer);
var
  P: Integer;
  Top: TIsoPoint;
begin
  P := PlayerIndex;
  if P < 0 then
  begin
    CamX := 0;
    CamY := 0;
    Exit;
  end;
  Top := WorldToScreen(Entities.Items[P].WorldX, Entities.Items[P].WorldY, 0, 0);
  CamX := Top.X - (WINDOW_W div 2);
  CamY := Top.Y + (TILE_HEIGHT div 2) - (WINDOW_H div 2);
end;

procedure UpdateHover(CamX, CamY: Integer);
var
  Tile: TIsoPoint;
  Ground: TTile;
begin
  Tile := ScreenToWorld(MouseX, MouseY, CamX, CamY);
  HoverX := Tile.X;
  HoverY := Tile.Y;
  Ground := GetTile(GameMap, 0, HoverX, HoverY);
  HoverValid := Ground.TileID > 0;
end;

procedure Vert(var V: TSDL_Vertex; X, Y: Integer; C: TSDL_Color);
begin
  V.position.x := X;
  V.position.y := Y;
  V.color := C;
  V.tex_coord.x := 0;
  V.tex_coord.y := 0;
end;

procedure FillTriMesh(Renderer: PSDL_Renderer; var V: array of TSDL_Vertex; Count: Integer);
var
  Idx: array[0..5] of cint;
begin
  Idx[0] := 0;
  Idx[1] := 1;
  Idx[2] := 2;
  Idx[3] := 0;
  Idx[4] := 2;
  Idx[5] := 3;
  if Count <> 4 then
    Exit;
  SDL_RenderGeometry(Renderer, nil, @V[0], 4, @Idx[0], 6);
end;

procedure FillDiamond(Renderer: PSDL_Renderer; TopX, TopY: Integer; C: TSDL_Color);
var
  D: TDiamond;
  V: array[0..3] of TSDL_Vertex;
begin
  D := DiamondAt(TopX, TopY);
  Vert(V[0], D.Top.X, D.Top.Y, C);
  Vert(V[1], D.Right.X, D.Right.Y, C);
  Vert(V[2], D.Bottom.X, D.Bottom.Y, C);
  Vert(V[3], D.Left.X, D.Left.Y, C);
  FillTriMesh(Renderer, V, 4);
end;

procedure FillQuad(Renderer: PSDL_Renderer; X0, Y0, X1, Y1, X2, Y2, X3, Y3: Integer; C: TSDL_Color);
var
  V: array[0..3] of TSDL_Vertex;
begin
  Vert(V[0], X0, Y0, C);
  Vert(V[1], X1, Y1, C);
  Vert(V[2], X2, Y2, C);
  Vert(V[3], X3, Y3, C);
  FillTriMesh(Renderer, V, 4);
end;

procedure FillRect(Renderer: PSDL_Renderer; X, Y, W, H: Integer; C: TSDL_Color);
var
  R: TSDL_Rect;
begin
  R.x := X;
  R.y := Y;
  R.w := W;
  R.h := H;
  SDL_SetRenderDrawColor(Renderer, C.r, C.g, C.b, C.a);
  SDL_RenderFillRect(Renderer, @R);
end;

procedure FillIsoBox(Renderer: PSDL_Renderer; TopX, TopY, Rise: Integer;
  TopC, LeftC, RightC: TSDL_Color);
var
  D: TDiamond;
begin
  D := DiamondAt(TopX, TopY);
  FillQuad(Renderer,
    D.Left.X, D.Left.Y,
    D.Bottom.X, D.Bottom.Y,
    D.Bottom.X, D.Bottom.Y - Rise,
    D.Left.X, D.Left.Y - Rise,
    LeftC);
  FillQuad(Renderer,
    D.Bottom.X, D.Bottom.Y,
    D.Right.X, D.Right.Y,
    D.Right.X, D.Right.Y - Rise,
    D.Bottom.X, D.Bottom.Y - Rise,
    RightC);
  FillDiamond(Renderer, TopX, TopY - Rise, TopC);
end;

procedure StrokeDiamond(Renderer: PSDL_Renderer; TopX, TopY: Integer; C: TSDL_Color);
var
  D: TDiamond;
  Pts: array[0..4] of TSDL_Point;
begin
  D := DiamondAt(TopX, TopY);
  Pts[0].x := D.Top.X;
  Pts[0].y := D.Top.Y;
  Pts[1].x := D.Right.X;
  Pts[1].y := D.Right.Y;
  Pts[2].x := D.Bottom.X;
  Pts[2].y := D.Bottom.Y;
  Pts[3].x := D.Left.X;
  Pts[3].y := D.Left.Y;
  Pts[4] := Pts[0];
  SDL_SetRenderDrawColor(Renderer, C.r, C.g, C.b, C.a);
  SDL_RenderDrawLines(Renderer, @Pts[0], 5);
end;

function TileVisible(TopX, TopY: Integer): Boolean;
const
  Margin = 120;
begin
  Result := (TopX > -Margin) and (TopX < WINDOW_W + Margin) and
            (TopY > -Margin - TREE_RISE) and (TopY < WINDOW_H + Margin);
end;

function DrawText(Renderer: PSDL_Renderer; X, Y: Integer; const Text: string;
  C: TSDL_Color): Integer;
var
  Surface: PSDL_Surface;
  Texture: PSDL_Texture;
  Dest: TSDL_Rect;
begin
  Result := 0;
  if (Font = nil) or (Text = '') then
    Exit;
  Surface := TTF_RenderUTF8_Blended(Font, PAnsiChar(Text), C);
  if Surface = nil then
    Exit;
  Texture := SDL_CreateTextureFromSurface(Renderer, Surface);
  if Texture <> nil then
  begin
    SDL_SetTextureBlendMode(Texture, SDL_BLENDMODE_BLEND);
    Dest.x := X;
    Dest.y := Y;
    Dest.w := Surface^.w;
    Dest.h := Surface^.h;
    SDL_RenderCopy(Renderer, Texture, nil, @Dest);
    SDL_DestroyTexture(Texture);
  end;
  Result := Surface^.h;
  SDL_FreeSurface(Surface);
end;

function DrawWrapped(Renderer: PSDL_Renderer; X, Y, Wrap: Integer; const Text: string;
  C: TSDL_Color): Integer;
var
  Surface: PSDL_Surface;
  Texture: PSDL_Texture;
  Dest: TSDL_Rect;
begin
  Result := 0;
  if (Font = nil) or (Text = '') then
    Exit;
  Surface := TTF_RenderUTF8_Blended_Wrapped(Font, PAnsiChar(Text), C, cuint32(Wrap));
  if Surface = nil then
    Exit;
  Texture := SDL_CreateTextureFromSurface(Renderer, Surface);
  if Texture <> nil then
  begin
    SDL_SetTextureBlendMode(Texture, SDL_BLENDMODE_BLEND);
    Dest.x := X;
    Dest.y := Y;
    Dest.w := Surface^.w;
    Dest.h := Surface^.h;
    SDL_RenderCopy(Renderer, Texture, nil, @Dest);
    SDL_DestroyTexture(Texture);
  end;
  Result := Surface^.h;
  SDL_FreeSurface(Surface);
end;

procedure DrawGround(Renderer: PSDL_Renderer; X, Y, TopX, TopY: Integer);
var
  ID: Integer;
  C, Edge: TSDL_Color;
begin
  ID := GetTile(GameMap, 0, X, Y).TileID;
  case ID of
    GROUND_GRASS:
      if ((X + Y) and 1) = 0 then
        C := RGBA(74, 122, 62, 255)
      else
        C := RGBA(86, 138, 70, 255);
    GROUND_DIRT:
      if ((X + Y) and 1) = 0 then
        C := RGBA(142, 116, 74, 255)
      else
        C := RGBA(156, 128, 82, 255);
    GROUND_WATER:
      if ((X + Y) and 1) = 0 then
        C := RGBA(48, 96, 148, 255)
      else
        C := RGBA(58, 112, 168, 255);
    else
      Exit;
  end;
  FillDiamond(Renderer, TopX, TopY, C);
  Edge := RGBA(Byte(C.r div 2), Byte(C.g div 2), Byte(C.b div 2), 255);
  StrokeDiamond(Renderer, TopX, TopY, Edge);
end;

procedure DrawObject(Renderer: PSDL_Renderer; X, Y, TopX, TopY: Integer);
begin
  case GetTile(GameMap, 1, X, Y).TileID of
    OBJ_WALL:
      FillIsoBox(Renderer, TopX, TopY, WALL_RISE,
        RGBA(176, 176, 168, 255),
        RGBA(96, 98, 104, 255),
        RGBA(132, 134, 138, 255));
    OBJ_TREE:
      FillIsoBox(Renderer, TopX, TopY, TREE_RISE,
        RGBA(46, 110, 52, 255),
        RGBA(92, 64, 40, 255),
        RGBA(70, 120, 64, 255));
    OBJ_GATE:
      FillIsoBox(Renderer, TopX, TopY, 22,
        RGBA(146, 108, 64, 255),
        RGBA(92, 64, 36, 255),
        RGBA(120, 82, 46, 255));
  end;
end;

procedure DrawActor(Renderer: PSDL_Renderer; TopX, TopY: Integer; Body, Head: TSDL_Color);
var
  CX, Feet: Integer;
begin
  CX := TopX;
  Feet := TopY + TILE_HEIGHT div 2;
  FillQuad(Renderer,
    CX - 5, Feet - ACTOR_RISE,
    CX + 5, Feet - ACTOR_RISE,
    CX + 5, Feet,
    CX - 5, Feet,
    Body);
  FillQuad(Renderer,
    CX, Feet - ACTOR_RISE - 8,
    CX + 5, Feet - ACTOR_RISE - 3,
    CX, Feet - ACTOR_RISE + 2,
    CX - 5, Feet - ACTOR_RISE - 3,
    Head);
end;

procedure DrawBar(Renderer: PSDL_Renderer; TopX, TopY, HP, MaxHP: Integer);
var
  R: TSDL_Rect;
  Feet, W: Integer;
begin
  if MaxHP <= 0 then
    Exit;
  Feet := TopY + TILE_HEIGHT div 2;
  W := (16 * HP) div MaxHP;
  if (HP > 0) and (W < 1) then
    W := 1;
  R.x := TopX - 8;
  R.y := Feet - ACTOR_RISE - 16;
  R.w := 16;
  R.h := 3;
  SDL_SetRenderDrawColor(Renderer, 40, 16, 16, 255);
  SDL_RenderFillRect(Renderer, @R);
  R.w := W;
  SDL_SetRenderDrawColor(Renderer, 70, 170, 70, 255);
  SDL_RenderFillRect(Renderer, @R);
end;

procedure DrawEntitiesAt(Renderer: PSDL_Renderer; X, Y, TopX, TopY: Integer);
var
  Pass, I: Integer;
  Kind: TEntityType;
  Body: TSDL_Color;
begin
  for Pass := 0 to 2 do
  begin
    case Pass of
      0: Kind := etItem;
      1: Kind := etNPC;
      else
        Kind := etPlayer;
    end;
    for I := 0 to Entities.Count - 1 do
      if Entities.Items[I].Active and (Entities.Items[I].Kind = Kind) and
         (Entities.Items[I].WorldX = X) and (Entities.Items[I].WorldY = Y) then
        case Kind of
          etItem:
            case DefOf(Catalog, Entities.Items[I].ItemID).Kind of
              ikQuest:
                FillDiamond(Renderer, TopX, TopY - 10, RGBA(90, 190, 190, 255));
              ikConsumable:
                FillDiamond(Renderer, TopX, TopY - 10, RGBA(190, 150, 70, 255));
              else
                FillDiamond(Renderer, TopX, TopY - 10, RGBA(214, 176, 64, 255));
            end;
          etNPC:
            if Entities.Items[I].SpriteID = SPRITE_CRATE then
              FillIsoBox(Renderer, TopX, TopY, 16,
                RGBA(168, 124, 62, 255),
                RGBA(110, 74, 36, 255),
                RGBA(140, 96, 48, 255))
            else
            begin
              if Entities.Items[I].Hostile then
                Body := RGBA(110, 36, 32, 255)
              else
                Body := RGBA(64, 86, 150, 255);
              DrawActor(Renderer, TopX, TopY, Body, RGBA(230, 206, 170, 255));
              if Entities.Items[I].Hostile then
                DrawBar(Renderer, TopX, TopY, Entities.Items[I].HP, Entities.Items[I].MaxHP);
            end;
          etPlayer:
            begin
              DrawActor(Renderer, TopX, TopY,
                RGBA(150, 48, 42, 255), RGBA(236, 210, 170, 255));
              DrawBar(Renderer, TopX, TopY, Entities.Items[I].HP, Entities.Items[I].MaxHP);
            end;
          else
            ;
        end;
  end;
end;

procedure DrawWorld(Renderer: PSDL_Renderer; CamX, CamY: Integer);
var
  Sum, X, Y, I: Integer;
  Top, HoverTop: TIsoPoint;
begin
  SDL_SetRenderDrawColor(Renderer, 16, 18, 24, 255);
  SDL_RenderClear(Renderer);

  for Sum := 0 to MAP_WIDTH + MAP_HEIGHT - 2 do
    for X := 0 to MAP_WIDTH - 1 do
    begin
      Y := Sum - X;
      if (Y < 0) or (Y >= MAP_HEIGHT) then
        Continue;
      Top := WorldToScreen(X, Y, CamX, CamY);
      if not TileVisible(Top.X, Top.Y) then
        Continue;
      DrawGround(Renderer, X, Y, Top.X, Top.Y);
      DrawObject(Renderer, X, Y, Top.X, Top.Y);
      DrawEntitiesAt(Renderer, X, Y, Top.X, Top.Y);
    end;

  for I := MoveCursor to MovePath.Count - 1 do
  begin
    Top := WorldToScreen(MovePath.X[I], MovePath.Y[I], CamX, CamY);
    StrokeDiamond(Renderer, Top.X, Top.Y, RGBA(240, 210, 90, 255));
  end;

  if HoverValid then
  begin
    HoverTop := WorldToScreen(HoverX, HoverY, CamX, CamY);
    FillDiamond(Renderer, HoverTop.X, HoverTop.Y, RGBA(255, 255, 255, 40));
    StrokeDiamond(Renderer, HoverTop.X, HoverTop.Y, RGBA(255, 236, 160, 255));
  end;
end;

procedure DrawTalk(Renderer: PSDL_Renderer);
var
  Y, I, N, CI, LineH, H: Integer;
  Color: TSDL_Color;
begin
  FillRect(Renderer, 16, 340, WINDOW_W - 32, 184, RGBA(12, 14, 18, 225));
  DrawText(Renderer, 32, 350, Book.Nodes[TalkNode].Speaker, RGBA(230, 200, 120, 255));
  H := DrawWrapped(Renderer, 32, 374, WINDOW_W - 80, Book.Nodes[TalkNode].Text,
    RGBA(230, 226, 214, 255));
  Y := 374 + H + 10;
  LineH := 22;
  N := ShownCount(TalkNode);
  if N = 0 then
    DrawText(Renderer, 32, Y, 'Leave', RGBA(230, 200, 120, 255))
  else
    for I := 0 to N - 1 do
    begin
      CI := VisibleChoice(TalkNode, I);
      if I = TalkChoice then
      begin
        FillRect(Renderer, 28, Y - 2, WINDOW_W - 72, LineH, RGBA(70, 58, 24, 255));
        Color := RGBA(240, 210, 120, 255);
      end
      else
        Color := RGBA(210, 206, 196, 255);
      DrawText(Renderer, 36, Y, IntToStr(I + 1) + '  ' + Book.Nodes[TalkNode].Choices[CI].Text, Color);
      Inc(Y, LineH);
    end;
end;

procedure DrawBag(Renderer: PSDL_Renderer);
var
  I, Seen, Y, Slot: Integer;
  Line: string;
begin
  FillRect(Renderer, WINDOW_W - 280, 16, 264, 320, RGBA(12, 14, 18, 225));
  DrawText(Renderer, WINDOW_W - 264, 24, 'Bag', RGBA(230, 200, 120, 255));
  if FilledSlots(Bag) = 0 then
    DrawText(Renderer, WINDOW_W - 264, 52, 'Empty.', RGBA(210, 206, 196, 255))
  else
  begin
    Seen := 0;
    Y := 52;
    for I := 0 to MAX_SLOTS - 1 do
      if Bag.Slots[I].ID <> 0 then
      begin
        Slot := I;
        if Seen = BagCursor then
          FillRect(Renderer, WINDOW_W - 272, Y - 2, 248, 22, RGBA(70, 58, 24, 255));
        Line := DefOf(Catalog, Bag.Slots[Slot].ID).Name;
        if Bag.Slots[Slot].Count > 1 then
          Line := Line + ' x' + IntToStr(Bag.Slots[Slot].Count);
        DrawText(Renderer, WINDOW_W - 264, Y, Line, RGBA(230, 226, 214, 255));
        Inc(Y, 22);
        Inc(Seen);
      end;
  end;
  DrawText(Renderer, WINDOW_W - 264, 304, 'Enter uses or equips', RGBA(160, 156, 146, 255));
end;

procedure DrawSheet(Renderer: PSDL_Renderer);
var
  P, Y, Q, H: Integer;
  Weapon, Armor, Journal: string;
begin
  P := PlayerIndex;
  if P < 0 then
    Exit;
  H := 200;
  for Q := 0 to GameStory.Count - 1 do
    if (GameStory.Quests[Q].Count > 0) and
       (GameStory.Quests[Q].Stages[GameStory.Quests[Q].At].Journal <> '') then
      Inc(H, 72);
  FillRect(Renderer, WINDOW_W - 280, 16, 264, H, RGBA(12, 14, 18, 225));
  Y := 24;
  DrawText(Renderer, WINDOW_W - 264, Y, Entities.Items[P].Name, RGBA(230, 200, 120, 255));
  Inc(Y, 28);
  DrawText(Renderer, WINDOW_W - 264, Y,
    'HP ' + IntToStr(Entities.Items[P].HP) + '/' + IntToStr(Entities.Items[P].MaxHP),
    RGBA(230, 226, 214, 255));
  Inc(Y, 22);
  DrawText(Renderer, WINDOW_W - 264, Y, 'Attack ' + IntToStr(AttackOf(P)),
    RGBA(230, 226, 214, 255));
  Inc(Y, 22);
  DrawText(Renderer, WINDOW_W - 264, Y, 'Armor ' + IntToStr(ArmorOf),
    RGBA(230, 226, 214, 255));
  Inc(Y, 28);
  if WeaponID = 0 then
    Weapon := 'none'
  else
    Weapon := DefOf(Catalog, WeaponID).Name;
  if ArmorID = 0 then
    Armor := 'none'
  else
    Armor := DefOf(Catalog, ArmorID).Name;
  DrawText(Renderer, WINDOW_W - 264, Y, 'Weapon  ' + Weapon, RGBA(230, 226, 214, 255));
  Inc(Y, 22);
  DrawText(Renderer, WINDOW_W - 264, Y, 'Armor  ' + Armor, RGBA(230, 226, 214, 255));
  for Q := 0 to GameStory.Count - 1 do
  begin
    if GameStory.Quests[Q].Count < 1 then
      Continue;
    Journal := GameStory.Quests[Q].Stages[GameStory.Quests[Q].At].Journal;
    if Journal = '' then
      Continue;
    Inc(Y, 28);
    DrawText(Renderer, WINDOW_W - 264, Y, GameStory.Quests[Q].Title, RGBA(230, 200, 120, 255));
    Inc(Y, 22);
    Inc(Y, DrawWrapped(Renderer, WINDOW_W - 264, Y, 240, Journal, RGBA(230, 226, 214, 255)));
  end;
end;

procedure DrawUI(Renderer: PSDL_Renderer);
begin
  case Panel of
    pnTalk: DrawTalk(Renderer);
    pnBag: DrawBag(Renderer);
    pnSheet: DrawSheet(Renderer);
    else
      DrawText(Renderer, 16, WINDOW_H - 28,
        'Click to walk.  E talk or attack.  I bag.  C sheet.  F5 save.  F9 load.',
        RGBA(180, 176, 166, 255));
  end;
  if LogFrames > 0 then
  begin
    DrawText(Renderer, 16, 12, LogText, RGBA(240, 230, 200, 255));
    Dec(LogFrames);
  end;
end;

procedure ExpectPlayerVisible(Renderer: PSDL_Renderer);
var
  Rect: TSDL_Rect;
  Pixel: cuint32;
  R, G, B: Byte;
begin
  Rect.x := WINDOW_W div 2;
  Rect.y := WINDOW_H div 2 - 8;
  Rect.w := 1;
  Rect.h := 1;
  Pixel := 0;
  if SDL_RenderReadPixels(Renderer, @Rect, SDL_PIXELFORMAT_RGBA32, @Pixel, 4) <> 0 then
    FailSDL('SDL_RenderReadPixels');
  R := Byte(Pixel and $FF);
  G := Byte((Pixel shr 8) and $FF);
  B := Byte((Pixel shr 16) and $FF);
  if (Abs(Integer(R) - 150) > 8) or (Abs(Integer(G) - 48) > 8) or
     (Abs(Integer(B) - 42) > 8) then
    Fail('player pixel is ' + IntToStr(R) + ',' + IntToStr(G) + ',' +
      IntToStr(B) + ' (expected the red coat)');
end;

procedure AssertWorld;
var
  P, X, Y, CamX, CamY: Integer;
  Top, Back: TIsoPoint;
  Moved: Boolean;
  SavedX, SavedY: Integer;
begin
  P := PlayerIndex;
  if P < 0 then
    Fail('player missing after load');
  if Entities.Items[P].HP <= 0 then
    Fail('player starts dead');
  X := Entities.Items[P].WorldX;
  Y := Entities.Items[P].WorldY;
  SavedX := X;
  SavedY := Y;
  CameraOf(CamX, CamY);
  Top := WorldToScreen(X, Y, CamX, CamY);
  Back := ScreenToWorld(Top.X, Top.Y + TILE_HEIGHT div 2, CamX, CamY);
  if (Back.X <> X) or (Back.Y <> Y) then
    Fail('player tile does not round-trip through the camera');

  if not FindPath(X, Y, X, Y - 1, @CanEnter, MovePath) or (MovePath.Count <> 1) then
    Fail('no one-step path north of the player');
  ClearPath(MovePath);

  Moved := False;
  if Walkable(X, Y - 1) and not ActorAt(X, Y - 1) then
  begin
    TryMove(0, -1);
    Moved := Entities.Items[P].WorldY = Y - 1;
  end
  else if Walkable(X + 1, Y) and not ActorAt(X + 1, Y) then
  begin
    TryMove(1, 0);
    Moved := Entities.Items[P].WorldX = X + 1;
  end;
  if not Moved then
    Fail('player has no open neighbor to step into');
  Entities.Items[P].WorldX := SavedX;
  Entities.Items[P].WorldY := SavedY;
end;

function ArgFrames: Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to ParamCount do
    if (ParamStr(I) = '--frames') and (I < ParamCount) then
      Result := StrToIntDef(ParamStr(I + 1), 3);
end;

procedure Loop(Frames: Integer);
var
  Window: PSDL_Window;
  Renderer: PSDL_Renderer;
  Event: TSDL_Event;
  Surface: PSDL_Surface;
  Running: Boolean;
  CamX, CamY, Drawn: Integer;
  Flags: cuint32;
begin
  if SDL_Init(SDL_INIT_VIDEO) <> 0 then
    FailSDL('SDL_Init');
  if TTF_Init() <> 0 then
    Fail('TTF_Init: ' + string(TTF_GetError));
  Font := TTF_OpenFont(PAnsiChar(FindFont), 16);
  if Font = nil then
    Fail('TTF_OpenFont: ' + string(TTF_GetError));
  Surface := TTF_RenderUTF8_Blended(Font, 'Ok', RGBA(255, 255, 255, 255));
  if (Surface = nil) or (Surface^.w < 4) then
    Fail('font did not render');
  SDL_FreeSurface(Surface);

  Window := SDL_CreateWindow('iso', SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
    WINDOW_W, WINDOW_H, SDL_WINDOW_SHOWN);
  if Window = nil then
    FailSDL('SDL_CreateWindow');

  Flags := SDL_RENDERER_ACCELERATED;
  if Frames = 0 then
    Flags := Flags or SDL_RENDERER_PRESENTVSYNC;
  Renderer := SDL_CreateRenderer(Window, -1, Flags);
  if Renderer = nil then
    Renderer := SDL_CreateRenderer(Window, -1, SDL_RENDERER_SOFTWARE);
  if Renderer = nil then
    FailSDL('SDL_CreateRenderer');
  SDL_SetRenderDrawBlendMode(Renderer, SDL_BLENDMODE_BLEND);

  Running := True;
  Drawn := 0;
  while Running do
  begin
    while SDL_PollEvent(@Event) <> 0 do
      case Event.type_ of
        SDL_QUITEV:
          Running := False;
        SDL_KEYDOWN:
          if Event.key.repeat_ = 0 then
            HandleKey(Event.key.keysym.scancode)
          else
            case Event.key.keysym.scancode of
              SDL_SCANCODE_UP, SDL_SCANCODE_W,
              SDL_SCANCODE_DOWN, SDL_SCANCODE_S,
              SDL_SCANCODE_LEFT, SDL_SCANCODE_A,
              SDL_SCANCODE_RIGHT, SDL_SCANCODE_D:
                HandleKey(Event.key.keysym.scancode);
              else
                ;
            end;
        SDL_MOUSEMOTION:
          begin
            MouseX := Event.motion.x;
            MouseY := Event.motion.y;
          end;
        SDL_MOUSEBUTTONDOWN:
          if (Event.button.button = SDL_BUTTON_LEFT) and (Panel = pnNone) then
          begin
            MouseX := Event.button.x;
            MouseY := Event.button.y;
            CameraOf(CamX, CamY);
            UpdateHover(CamX, CamY);
            if HoverValid then
              BeginMoveTo(HoverX, HoverY);
          end;
      end;

    if QuitGame then
      Running := False;
    AdvancePath;
    CameraOf(CamX, CamY);
    UpdateHover(CamX, CamY);
    DrawWorld(Renderer, CamX, CamY);
    DrawUI(Renderer);
    Inc(Drawn);
    if (Frames > 0) and (Drawn >= Frames) then
    begin
      ExpectPlayerVisible(Renderer);
      Running := False;
    end;
    SDL_RenderPresent(Renderer);
  end;

  SDL_DestroyRenderer(Renderer);
  SDL_DestroyWindow(Window);
  TTF_CloseFont(Font);
  Font := nil;
  TTF_Quit;
  SDL_Quit;
end;

var
  Frames: Integer;
  Error: string;
begin
  if not LoadCatalog(Catalog, FindData('items.txt'), Error) then
    Fail(Error);
  if not LoadBook(Book, FindData('talk.txt'), Error) then
    Fail(Error);
  if FindNode(Book, 'mara.hello') < 0 then
    Fail('talk file has no mara.hello');
  if not LoadQuests(GameStory, FindData('quests.txt'), Error) then
    Fail(Error);
  if not LoadCast(Cast, FindData('actors.txt'), Error) then
    Fail(Error);
  ClearInventory(Bag);
  WeaponID := 0;
  ArmorID := 0;
  WorldFile := FindData('demo.map');
  LoadWorld(WorldFile);
  AssertWorld;
  Randomize;
  Frames := ArgFrames;
  if Frames = 0 then
    Writeln('click to walk, E talks or attacks, I bag, C sheet, F5 saves, F9 loads');
  Loop(Frames);
  if Frames > 0 then
    Writeln('ok');
end.
