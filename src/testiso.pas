program testiso;

{$mode objfpc}{$H+}

{ Headless checks. No SDL. }

uses
  SysUtils, IsoMath, Map, Entity, Path, Items, Talk, Resolve, Story, Save, Actors, Place, Fuzzy;

var
  Failed: Integer;

procedure WriteText(const FileName, Body: string); forward;

procedure Expect(Cond: Boolean; const Msg: string);
begin
  if not Cond then
  begin
    Writeln('FAIL: ', Msg);
    Inc(Failed);
  end;
end;

procedure ExpectNear(Got, Want, Tol: Double; const Msg: string);
begin
  Expect(Abs(Got - Want) <= Tol,
    Msg + ' got ' + FloatToStr(Got) + ' want ' + FloatToStr(Want));
end;

procedure TestScreen(WorldX, WorldY, CameraX, CameraY: Integer);
var
  Top, Back: TIsoPoint;
begin
  Top := WorldToScreen(WorldX, WorldY, CameraX, CameraY);
  Back := ScreenToWorld(Top.X, Top.Y + TILE_HEIGHT div 2, CameraX, CameraY);
  Expect((Back.X = WorldX) and (Back.Y = WorldY),
    'center round-trip ' + IntToStr(WorldX) + ',' + IntToStr(WorldY));
end;

procedure TestKnownPick;
var
  P: TIsoPoint;
begin
  { Interior of tile (1,0). The integer-div inverse returns (0,0) here. }
  P := ScreenToWorld(20, 28, 0, 0);
  Expect((P.X = 1) and (P.Y = 0), 'pick (20,28) is tile (1,0)');

  P := ScreenToWorld(0, 16, 0, 0);
  Expect((P.X = 0) and (P.Y = 0), 'center of origin tile');

  P := WorldToScreen(1, 0, 0, 0);
  Expect((P.X = TILE_WIDTH div 2) and (P.Y = TILE_HEIGHT div 2),
    'tile (1,0) top corner');
  P := WorldToScreen(0, 1, 0, 0);
  Expect((P.X = -(TILE_WIDTH div 2)) and (P.Y = TILE_HEIGHT div 2),
    'tile (0,1) top corner');
end;

procedure TestDepth;
var
  D: TDiamond;
begin
  Expect(DepthKey(2, 3) = 5, 'depth key is x+y');
  Expect(InFront(1, 0, 0, 0), '(1,0) draws after (0,0)');
  Expect(not InFront(0, 0, 1, 0), '(0,0) is behind (1,0)');
  Expect(InFront(1, 0, 0, 1), 'equal depth breaks ties by X');
  Expect(not InFront(0, 1, 1, 0), 'tie prefers the larger X in front');

  D := DiamondAt(10, 20);
  Expect((D.Top.X = 10) and (D.Top.Y = 20), 'diamond top');
  Expect(D.Right.X = 10 + TILE_WIDTH div 2, 'diamond right');
  Expect(D.Bottom.Y = 20 + TILE_HEIGHT, 'diamond bottom');
  Expect(D.Left.X = 10 - TILE_WIDTH div 2, 'diamond left');
end;

procedure TestMap;
var
  M: TGameMap;
  Tile, Got: TTile;
begin
  ClearMap(M);
  Expect(GetTile(M, 0, 0, 0).TileID = 0, 'cleared tile is empty');
  Expect(not IsBlocked(M, 3, 4), 'cleared tile is open');

  Tile.TileID := 7;
  Tile.Blocking := False;
  SetTile(M, 0, 3, 4, Tile);
  Tile.TileID := 1;
  Tile.Blocking := True;
  SetTile(M, 1, 3, 4, Tile);

  Got := GetTile(M, 0, 3, 4);
  Expect((Got.TileID = 7) and not Got.Blocking, 'ground tile stored');
  Expect(IsBlocked(M, 3, 4), 'object layer blocks the cell');
  Expect(GetTile(M, 0, -1, 0).TileID = -1, 'out of range read');
  Expect(IsBlocked(M, -1, 0), 'out of range is solid');
  Expect(GetTile(M, 9, 0, 0).Blocking, 'bad layer is solid');

  Tile.TileID := 99;
  Tile.Blocking := True;
  SetTile(M, 0, MAP_WIDTH, 0, Tile);
  Expect(GetTile(M, 0, 0, 0).TileID = 0, 'out of range write is ignored');
end;

procedure TestEntities;
var
  List: TEntityList;
  I, Player, Slot, Extra: Integer;
begin
  ClearEntities(List);
  Expect(FindPlayer(List) = -1, 'no player yet');
  Player := AddEntity(List, etPlayer, 4, 5, 0);
  Slot := AddEntity(List, etNPC, 6, 5, 1);
  Expect(Player = 0, 'first entity is slot 0');
  Expect(Slot = 1, 'second entity is slot 1');
  Expect(FindPlayer(List) = Player, 'find player');
  Expect(EntityAt(List, 6, 5) = Slot, 'find by cell');

  RemoveEntity(List, Player);
  Expect(FindPlayer(List) = -1, 'removed player is gone');
  Extra := AddEntity(List, etItem, 1, 1, 2);
  Expect(Extra = Player, 'add reuses a free slot');
  Expect(List.Items[Extra].Kind = etItem, 'reused slot has the new kind');

  ClearEntities(List);
  for I := 1 to MAX_ENTITIES do
    Expect(AddEntity(List, etTrigger, 0, 0, 0) = I - 1, 'fill slot ' + IntToStr(I));
  Expect(AddEntity(List, etItem, 0, 0, 0) = -1, 'full list returns -1');
end;

var
  Blocked: array[0..31, 0..31] of Boolean;
  Limit: Integer;

function TestEnter(X, Y: Integer): Boolean;
begin
  if (X < 0) or (Y < 0) or (X >= Limit) or (Y >= Limit) then
    Exit(False);
  Result := not Blocked[X, Y];
end;

procedure ClearBlocks(Size: Integer);
var
  X, Y: Integer;
begin
  Limit := Size;
  for X := 0 to 31 do
    for Y := 0 to 31 do
      Blocked[X, Y] := False;
end;

procedure ExpectLinked(const APath: TPath; X0, Y0: Integer);
var
  I, PX, PY, DX, DY: Integer;
begin
  PX := X0;
  PY := Y0;
  for I := 0 to APath.Count - 1 do
  begin
    DX := Abs(APath.X[I] - PX);
    DY := Abs(APath.Y[I] - PY);
    Expect((DX <= 1) and (DY <= 1) and ((DX <> 0) or (DY <> 0)),
      'path step leaves the grid');
    PX := APath.X[I];
    PY := APath.Y[I];
  end;
end;

procedure TestPath;
var
  APath: TPath;
  I: Integer;
  SawWall: Boolean;
begin
  ClearBlocks(8);
  Expect(FindPath(0, 0, 0, 0, @TestEnter, APath) and (APath.Count = 0),
    'already there is an empty path');
  Expect(FindPath(0, 0, 3, 0, @TestEnter, APath) and (APath.Count = 3),
    'straight path is three steps');
  Expect((APath.X[2] = 3) and (APath.Y[2] = 0), 'straight path ends on the goal');
  ExpectLinked(APath, 0, 0);

  Expect(FindPath(0, 0, 2, 2, @TestEnter, APath) and (APath.Count = 2),
    'open diagonal is two steps');
  Expect((APath.X[0] = 1) and (APath.Y[0] = 1), 'first diagonal step');

  Blocked[1, 0] := True;
  Blocked[0, 1] := True;
  Expect(not FindPath(0, 0, 1, 1, @TestEnter, APath),
    'diagonal through two walls is refused');

  ClearBlocks(8);
  Blocked[2, 0] := True;
  Blocked[2, 1] := True;
  Blocked[2, 2] := True;
  Expect(FindPath(0, 1, 4, 1, @TestEnter, APath), 'path goes around a wall');
  Expect((APath.Count > 0) and (APath.X[APath.Count - 1] = 4) and
    (APath.Y[APath.Count - 1] = 1), 'detour ends on the goal');
  SawWall := False;
  for I := 0 to APath.Count - 1 do
    if (APath.X[I] = 2) and (APath.Y[I] <= 2) then
      SawWall := True;
  Expect(not SawWall, 'detour does not enter the wall');
  ExpectLinked(APath, 0, 1);

  ClearBlocks(4);
  for I := 0 to 3 do
  begin
    Blocked[I, 0] := True;
    Blocked[I, 3] := True;
    Blocked[0, I] := True;
    Blocked[3, I] := True;
  end;
  Blocked[1, 1] := False;
  Expect(not FindPath(1, 1, 5, 1, @TestEnter, APath), 'boxed start has no path');

  ClearBlocks(6);
  Blocked[0, 0] := True;
  Expect(FindPath(0, 0, 2, 0, @TestEnter, APath) and (APath.Count = 2),
    'the mover can leave a cell the callback rejects');
end;

procedure TestItems;
var
  Cat: TCatalog;
  Inv: TInventory;
  Error: string;
  I: Integer;
begin
  ClearCatalog(Cat);
  ClearInventory(Inv);
  Expect(not GiveItem(Inv, 0, 1), 'id 0 is not an item');
  Expect(GiveItem(Inv, 2, 1) and GiveItem(Inv, 2, 2), 'stack a consumable');
  Expect(CountOf(Inv, 2) = 3, 'stack count');
  Expect(FilledSlots(Inv) = 1, 'stack uses one slot');
  Expect(not TakeItem(Inv, 2, 4), 'cannot take more than carried');
  Expect(CountOf(Inv, 2) = 3, 'failed take leaves the stack');
  Expect(TakeItem(Inv, 2, 2) and (CountOf(Inv, 2) = 1), 'take part of a stack');

  ClearInventory(Inv);
  for I := 1 to MAX_SLOTS do
    Expect(GiveItem(Inv, 10 + I, 1), 'fill slot ' + IntToStr(I));
  Expect(not GiveItem(Inv, 99, 1), 'full bag refuses a new id');

  Expect(not LoadCatalog(Cat, 'data/no-such-items.txt', Error), 'missing catalog');
  Expect(LoadCatalog(Cat, 'data/items.txt', Error), Error);
  Expect(Cat.Defs[1].Used and (Cat.Defs[1].Kind = ikWeapon) and (Cat.Defs[1].Power = 3) and
    (Cat.Defs[1].Tag = 'knife') and (Cat.Defs[1].Name = 'Rusty Knife'), 'knife def');
  Expect(Cat.Defs[2].Kind = ikConsumable, 'loaf def');
  Expect((Cat.Defs[3].Kind = ikQuest) and (Cat.Defs[3].Name = 'Old Key'), 'key def');
end;

procedure TestTalk;
var
  Book: TBook;
  Error: string;
  N, I, KeyChoice: Integer;
begin
  Expect(not LoadBook(Book, 'data/no-such-talk.txt', Error), 'missing talk file');
  Expect(LoadBook(Book, 'data/talk.txt', Error), Error);
  N := FindNode(Book, 'mara.hello');
  Expect(N >= 0, 'mara.hello exists');
  Expect(Book.Nodes[N].Speaker = 'Mara', 'speaker');
  Expect(Book.Nodes[N].ChoiceCount = 3, 'three choices');
  KeyChoice := -1;
  for I := 0 to Book.Nodes[N].ChoiceCount - 1 do
    if Book.Nodes[N].Choices[I].NeedItem = 3 then
      KeyChoice := I;
  Expect(KeyChoice >= 0, 'key choice is conditional');
  Expect(Book.Nodes[N].Choices[KeyChoice].NextID = 'mara.havekey', 'key choice target');
  Expect(Book.Nodes[N].Choices[KeyChoice].NeedFlag = '', 'item choice has no flag');
  Expect(FindNode(Book, 'mara.havekey') >= 0, 'havekey node');
  Expect(FindNode(Book, 'mara.where') >= 0, 'where node');
  Expect(FindNode(Book, 'chest.lock') >= 0, 'lockbox node');
  Expect(Pos('bandit', Book.Nodes[N].Text) > 0, 'hello text');

  WriteText('/tmp/pascal-iso-talk.txt',
    '@a Speaker' + LineEnding +
    'Hello.' + LineEnding +
    '> Hidden | end | flag road.open' + LineEnding +
    '> Open | end' + LineEnding);
  Expect(LoadBook(Book, '/tmp/pascal-iso-talk.txt', Error), Error);
  N := FindNode(Book, 'a');
  Expect(Book.Nodes[N].Choices[0].NeedFlag = 'road.open', 'flag hides a choice');
  Expect(Book.Nodes[N].Choices[1].NeedFlag = '', 'plain choice has no flag');
  DeleteFile('/tmp/pascal-iso-talk.txt');
end;

procedure WriteText(const FileName, Body: string);
var
  F: Text;
begin
  Assign(F, FileName);
  Rewrite(F);
  Write(F, Body);
  Close(F);
end;

procedure TestStory;
var
  Game, Loaded: TStory;
  Ents: TEntityList;
  Inv: TInventory;
  Error, Note: string;
  X, Y, HP, MaxHP, Atk, Wid, Aid, Bandit, Knife: Integer;
begin
  Expect(not LoadQuests(Game, 'data/no-such-quests.txt', Error), 'missing quest file');
  Expect(LoadQuests(Game, 'data/quests.txt', Error), Error);
  Expect(QuestStage(Game, 'oldkey') = 'start', 'quest starts at the first stage');
  ClearInventory(Inv);
  Expect(not Advance(Game, Inv, 0, 0, Note), 'start waits for Mara');

  Expect(SetFlag(Game, 'talk.mara.hello'), 'talk flag stored');
  Expect(Advance(Game, Inv, 0, 0, Note), 'hello advances the quest');
  Expect(QuestStage(Game, 'oldkey') = 'rumor', 'rumor stage');
  Expect(Pos('bandit', Note) > 0, 'rumor journal');
  Expect(HasFlag(Game, 'quest.oldkey.rumor'), 'stage flag');

  Expect(GiveItem(Inv, 3, 1), 'carry the key');
  Expect(Advance(Game, Inv, 0, 0, Note), 'the key advances the quest');
  Expect(QuestStage(Game, 'oldkey') = 'carried', 'carried stage');

  SetFlag(Game, 'talk.mara.havekey');
  Expect(Advance(Game, Inv, 0, 0, Note), 'returning the key finishes');
  Expect(QuestStage(Game, 'oldkey') = 'done', 'done stage');
  Expect(HasFlag(Game, 'quest.oldkey.done'), 'done flag');

  ClearEntities(Ents);
  Bandit := AddEntity(Ents, etNPC, 1, 1, 0);
  Ents.Items[Bandit].Tag := 'bandit';
  Knife := AddEntity(Ents, etItem, 2, 2, 0);
  Ents.Items[Knife].Tag := 'knife';
  SetFlag(Game, 'npc.bandit');
  ApplyFlags(Ents, Game);
  Expect(not Ents.Items[Bandit].Active, 'a dead npc is removed');
  Expect(Ents.Items[Knife].Active, 'an uncollected item stays');
  SetFlag(Game, 'item.knife');
  ApplyFlags(Ents, Game);
  Expect(not Ents.Items[Knife].Active, 'a collected item is removed');

  Expect(WriteSave('/tmp/pascal-iso-save.txt', 8, 9, 11, 14, 2, 1, 0, Inv, Game, Error), Error);
  Expect(LoadQuests(Loaded, 'data/quests.txt', Error), Error);
  SetFlag(Loaded, 'keep.me');
  Expect(ReadSave('/tmp/pascal-iso-save.txt', Loaded, X, Y, HP, MaxHP, Atk, Wid, Aid, Inv, Error),
    Error);
  Expect((X = 8) and (Y = 9), 'saved tile');
  Expect((HP = 11) and (MaxHP = 14) and (Atk = 2), 'saved body');
  Expect((Wid = 1) and (Aid = 0), 'saved gear');
  Expect(CountOf(Inv, 3) = 1, 'saved bag');
  Expect(QuestStage(Loaded, 'oldkey') = 'done', 'saved stage');
  Expect(HasFlag(Loaded, 'npc.bandit'), 'saved flag');
  Expect(not HasFlag(Loaded, 'keep.me'), 'load replaces flags');
  DeleteFile('/tmp/pascal-iso-save.txt');

  WriteText('/tmp/pascal-iso-save.txt',
    'player 4 5' + LineEnding +
    'hp 9 14' + LineEnding +
    'attack 2' + LineEnding +
    'quest oldkey carried' + LineEnding);
  Expect(LoadQuests(Loaded, 'data/quests.txt', Error), Error);
  SetFlag(Loaded, 'keep.me');
  Expect(ReadSave('/tmp/pascal-iso-save.txt', Loaded, X, Y, HP, MaxHP, Atk, Wid, Aid, Inv, Error),
    Error);
  Expect(QuestStage(Loaded, 'oldkey') = 'carried', 'stage from a short save');
  Expect(HasFlag(Loaded, 'quest.oldkey.carried'), 'stage flag is restored');
  Expect(not HasFlag(Loaded, 'keep.me'), 'short load replaces flags');
  DeleteFile('/tmp/pascal-iso-save.txt');

  WriteText('/tmp/pascal-iso-save.txt', 'player 1 2' + LineEnding + 'hp no' + LineEnding);
  Expect(LoadQuests(Loaded, 'data/quests.txt', Error), Error);
  SetFlag(Loaded, 'keep.me');
  Expect(not ReadSave('/tmp/pascal-iso-save.txt', Loaded, X, Y, HP, MaxHP, Atk, Wid, Aid, Inv, Error),
    'bad save fails');
  Expect(HasFlag(Loaded, 'keep.me'), 'a failed load leaves the story');
  DeleteFile('/tmp/pascal-iso-save.txt');

  WriteText('/tmp/pascal-iso-quests.txt',
    '@q Title' + LineEnding +
    'stage a' + LineEnding +
    '  when flying -> b' + LineEnding);
  Expect(not LoadQuests(Loaded, '/tmp/pascal-iso-quests.txt', Error), 'unknown condition fails');
  Expect(Pos('flying', Error) > 0, 'the bad word is named');
  Expect(Loaded.Count = 0, 'a bad quest file leaves nothing');

  WriteText('/tmp/pascal-iso-quests.txt',
    '@q Title' + LineEnding +
    'stage a' + LineEnding +
    '  when has 1 -> missing' + LineEnding);
  Expect(not LoadQuests(Loaded, '/tmp/pascal-iso-quests.txt', Error), 'unknown stage fails');
  Expect(Pos('missing', Error) > 0, 'the missing stage is named');
  DeleteFile('/tmp/pascal-iso-quests.txt');
end;

procedure TestCast;
var
  Cast: TCast;
  Legend: TLegend;
  Bars: TBarriers;
  Area: TGameMap;
  Tale: TStory;
  Error: string;
  N: Integer;
  Tile: TTile;
begin
  Expect(not LoadCast(Cast, 'data/no-such-actors.txt', Error), 'missing actors file');
  Expect(LoadCast(Cast, 'data/actors.txt', Error), Error);
  N := FindActor(Cast, 'player');
  Expect(N >= 0, 'player actor');
  Expect((Cast.Defs[N].Name = 'Wanderer') and (Cast.Defs[N].HP = 14) and
    (Cast.Defs[N].Attack = 2), 'player stats');
  N := FindActor(Cast, 'mara');
  Expect((N >= 0) and (Cast.Defs[N].Talk = 'mara.hello') and not Cast.Defs[N].Hostile,
    'mara comes from the file');
  N := FindActor(Cast, 'bandit');
  Expect((N >= 0) and Cast.Defs[N].Hostile and (Cast.Defs[N].Attack = 2), 'bandit is hostile');
  N := FindActor(Cast, 'chest');
  Expect((N >= 0) and (Cast.Defs[N].Sprite = SPRITE_CRATE) and
    (Cast.Defs[N].Talk = 'chest.lock'), 'lockbox is a crate');

  ClearLegend(Legend);
  Expect(ParsePlace(Legend, 'place e actor bandit item key dirt', Error), Error);
  Expect((Legend[Ord('e')].Kind = pkBoth) and (Legend[Ord('e')].Actor = 'bandit') and
    (Legend[Ord('e')].Item = 'key') and (Legend[Ord('e')].Ground = gdDirt),
    'a letter can place an actor and an item');
  Expect(ParsePlace(Legend, 'place G barrier quest.oldkey.done', Error), Error);
  Expect((Legend[Ord('G')].Kind = pkBarrier) and
    (Legend[Ord('G')].Flag = 'quest.oldkey.done'), 'a letter can be a fence');
  Expect(not ParsePlace(Legend, 'place . item knife', Error), 'engine tiles stay engine tiles');
  Expect(not ParsePlace(Legend, 'place e actor mara', Error), 'a letter is only placed once');

  ClearMap(Area);
  ClearBarriers(Bars);
  ClearStory(Tale);
  Expect(AddBarrier(Bars, 4, 5, 'quest.oldkey.done'), 'barrier cell stored');
  ApplyBarriers(Area, Bars, Tale, 3);
  Tile := GetTile(Area, 1, 4, 5);
  Expect(Tile.Blocking and (Tile.TileID = 3), 'a fence is shut without its flag');
  SetFlag(Tale, 'quest.oldkey.done');
  ApplyBarriers(Area, Bars, Tale, 3);
  Tile := GetTile(Area, 1, 4, 5);
  Expect((not Tile.Blocking) and (Tile.TileID = 0), 'the flag opens the fence');
end;

procedure TestResolve;
var
  F: TFactors;
  R: TResult;
begin
  SetReference(10);
  SetTone(tnNormal);
  SetModel(moLogistic);

  ExpectNear(Chance(10, 10), 0.5, 1e-9, 'matched is 50%');
  ExpectNear(Chance(11.5, 10), 0.65, 0.01, 'one step ahead');
  ExpectNear(Chance(10, DifficultyValue('hard')), 0.22, 0.015, 'hard');
  ExpectNear(Chance(10, DifficultyValue('very_hard')), 0.10, 0.015, 'very hard');
  ExpectNear(Chance(10, DifficultyValue('extreme')), 0.04, 0.015, 'extreme');
  ExpectNear(Chance(10, DifficultyValue('near_impossible')), 0.01, 0.01, 'near impossible');
  Expect(DifficultyValue('standard') = 10, 'standard is the reference');
  Expect(DifficultyValue('easy') = 7, 'easy is two steps down');
  Expect(DifficultyValue('nope') = 10, 'unknown difficulty is standard');

  SetTone(tnGrimdark);
  ExpectNear(Chance(10, 10), 0.35, 0.015, 'grimdark matched');
  SetTone(tnTough);
  ExpectNear(Chance(10, 10), 0.42, 0.015, 'tough matched');
  SetTone(tnHeroic);
  ExpectNear(Chance(10, 10), 0.58, 0.015, 'heroic matched');
  SetTone(tnCinematic);
  ExpectNear(Chance(10, 10), 0.65, 0.015, 'cinematic matched');
  SetTone(tnNormal);

  SetModel(moLinear);
  ExpectNear(Chance(10, 10), 0.5, 1e-9, 'linear matched is 50%');
  SetModel(moLogistic);

  R := ResolveSkillAt(10, 10, NoFactors, 0);
  Expect(R.Success and (R.Degree = dgCriticalSuccess), 'roll 0 is a critical success');
  R := ResolveSkillAt(10, 10, NoFactors, 0.5);
  Expect(R.Success and (R.Degree = dgNarrowSuccess), 'the line is a narrow success');
  R := ResolveSkillAt(10, 10, NoFactors, 0.99);
  Expect((not R.Success) and (R.Degree = dgCriticalFailure), 'roll 0.99 is a critical failure');

  ClearFactors(F);
  Expect(AddTermFactor(F, 'moderate', fsPlayer, True, 'burden'), 'penalty stored');
  R := ResolveSkillAt(10, 10, F, 0);
  ExpectNear(R.Probability, Chance(7.75, 10), 1e-9, 'moderate penalty');
  Expect(R.Probability < Chance(10, 10), 'penalty lowers the chance');

  ClearFactors(F);
  Expect(AddTermFactor(F, 'nope', fsPlayer, False, 'mystery'), 'unknown term stored');
  R := ResolveSkillAt(10, 10, F, 0);
  ExpectNear(R.Probability, Chance(10, 10), 1e-9, 'unknown factor adds nothing');
  Expect(Pos('unknown', R.Note) > 0, 'unknown factor is noted');

  R := ResolveOpposedAt(5, 2, NoFactors, 0, 0);
  Expect(R.Success, 'opposed swing lands on a perfect roll');
  ExpectNear(R.Margin, 3, 1e-9, 'opposed margin');
  ExpectNear(R.Probability, Chance(5, 2), 1e-9, 'opposed probability');

  R := ResolveOpposedAt(10, 5, NoFactors, 3, 0);
  ExpectNear(R.Difficulty, 8, 1e-9, 'circumstance adds to the opponent');
  ExpectNear(R.Margin, 2, 1e-9, 'circumstance margin');

  ClearFactors(F);
  Expect(AddTermFactor(F, 'moderate', fsWorld, True, 'mud'), 'world factor stored');
  R := ResolveOpposedAt(5, 2, F, 0, 0);
  ExpectNear(R.Difficulty, 3.5, 1e-9, 'world factor scales with the task');

  ClearFactors(F);
  Expect(AddValueFactor(F, fsWorld, 2, 'armor'), 'armor stored');
  R := ResolveOpposedAt(5, 2, F, 0, 0);
  ExpectNear(R.Difficulty, 4, 1e-9, 'armor raises difficulty');

  SetReference(10);
  SetTone(tnNormal);
  SetModel(moLogistic);
end;

function LoadFuzzyBody(var Eng: TFuzzy; const Body: string; out Error: string): Boolean;
begin
  WriteText('/tmp/pascal-iso-fuzzy.txt', Body);
  Result := LoadFuzzy(Eng, '/tmp/pascal-iso-fuzzy.txt', Error);
end;

procedure TestFuzzy;
var
  Eng: TFuzzy;
  Term: TTerm;
  Error: string;
  Tip: Double;
begin
  Term.Kind := tkTriangle;
  Term.A := 0;
  Term.B := 5;
  Term.C := 10;
  ExpectNear(TermMembership(Term, 0), 0, 1e-12, 'triangle left foot');
  ExpectNear(TermMembership(Term, 2.5), 0.5, 1e-12, 'triangle rise');
  ExpectNear(TermMembership(Term, 5), 1, 1e-12, 'triangle peak');
  ExpectNear(TermMembership(Term, 7.5), 0.5, 1e-12, 'triangle fall');
  ExpectNear(TermMembership(Term, 10), 0, 1e-12, 'triangle right foot');
  Term.A := 0;
  Term.B := 0;
  Term.C := 10;
  ExpectNear(TermMembership(Term, 0), 1, 1e-12, 'left triangle shoulder');
  ExpectNear(TermMembership(Term, 10), 0, 1e-12, 'left triangle foot');
  Term.A := 0;
  Term.B := 10;
  Term.C := 10;
  ExpectNear(TermMembership(Term, 0), 0, 1e-12, 'right triangle foot');
  ExpectNear(TermMembership(Term, 5), 0.5, 1e-12, 'right triangle rise');
  ExpectNear(TermMembership(Term, 10), 1, 1e-12, 'right triangle peak');

  Term.Kind := tkTrapezoid;
  Term.A := -2;
  Term.B := 0;
  Term.C := 1;
  Term.D := 3;
  ExpectNear(TermMembership(Term, -2), 0, 1e-12, 'trap left foot');
  ExpectNear(TermMembership(Term, -1), 0.5, 1e-12, 'trap rise');
  ExpectNear(TermMembership(Term, 0), 1, 1e-12, 'trap plateau start');
  ExpectNear(TermMembership(Term, 1), 1, 1e-12, 'trap plateau end');
  ExpectNear(TermMembership(Term, 2), 0.5, 1e-12, 'trap fall');
  ExpectNear(TermMembership(Term, 3), 0, 1e-12, 'trap right foot');

  Term.Kind := tkGaussian;
  Term.A := 0;
  Term.B := 1.5;
  ExpectNear(TermMembership(Term, 0), 1, 1e-12, 'gaussian peak');
  ExpectNear(TermMembership(Term, 1.5), Exp(-0.5), 1e-12, 'gaussian one sigma');

  Term.Kind := tkSigmoid;
  Term.A := 0;
  Term.B := 1;
  ExpectNear(TermMembership(Term, 0), 0.5, 1e-12, 'sigmoid center');
  Expect(TermMembership(Term, 1e9) > 0.999, 'rising sigmoid stays finite');
  Term.B := -1;
  Expect(TermMembership(Term, 1e9) < 0.001, 'falling sigmoid stays finite');

  Term.Kind := tkLeft;
  Term.A := 2;
  Term.B := 6;
  ExpectNear(TermMembership(Term, 0), 1, 1e-12, 'left shoulder outside');
  ExpectNear(TermMembership(Term, 2), 1, 1e-12, 'left shoulder start');
  ExpectNear(TermMembership(Term, 4), 0.5, 1e-12, 'left shoulder mid');
  ExpectNear(TermMembership(Term, 6), 0, 1e-12, 'left shoulder end');
  Term.Kind := tkRight;
  ExpectNear(TermMembership(Term, 2), 0, 1e-12, 'right shoulder start');
  ExpectNear(TermMembership(Term, 4), 0.5, 1e-12, 'right shoulder mid');
  ExpectNear(TermMembership(Term, 6), 1, 1e-12, 'right shoulder end');
  ExpectNear(TermMembership(Term, 9), 1, 1e-12, 'right shoulder outside');

  ExpectNear(HedgeOf(hgNone, 0.4), 0.4, 1e-12, 'plain hedge');
  ExpectNear(HedgeOf(hgNot, 0.2), 0.8, 1e-12, 'not hedge');
  ExpectNear(HedgeOf(hgVery, 0.5), 0.25, 1e-12, 'very hedge');
  ExpectNear(HedgeOf(hgSomewhat, 0.25), 0.5, 1e-12, 'somewhat hedge');

  Expect(LoadFuzzy(Eng, 'data/tipper.txt', Error), Error);
  Expect(Eng.Inputs = 2, 'tipper inputs');
  Expect(Eng.Outputs = 1, 'tipper output');
  Expect(Eng.RuleCount = 3, 'tipper rules');
  Expect(Eng.Samples = 101, 'tipper samples');
  Expect(Eng.Kind = infMamdani, 'tipper is mamdani');
  Expect(Eng.AndOp = aoMin, 'tipper and is min');
  Expect(Eng.OrOp = ooMax, 'tipper or is max');
  Expect(Eng.Imply = imMin, 'tipper imply is min');
  Expect(Eng.Agg = agMax, 'tipper agg is max');
  Expect(Eng.Defuzz = dfCentroid, 'tipper centroid');
  Expect(Eng.Vars[0].Terms[0].Kind = tkGaussian, 'poor is gaussian');
  ExpectNear(Eng.Vars[0].Terms[0].A, 0, 1e-12, 'gaussian center is first');
  ExpectNear(Eng.Vars[0].Terms[0].B, 1.5, 1e-12, 'gaussian sigma is second');
  Expect(Eng.Rules[0].Count = 2, 'cheap rule has two atoms');
  Expect(Eng.Rules[0].Atoms[0].OrNext, 'cheap rule uses or');
  Expect(Eng.Rules[0].Atoms[0].Hedge = hgNone, 'plain atom');
  Expect(Eng.Rules[2].Atoms[0].OrNext, 'generous rule uses or');
  Expect(not EvalOutput(Eng, 'tip', Tip), 'unset inputs refuse');
  Expect(SetInput(Eng, 'service', 1), 'service set');
  Expect(not EvalOutput(Eng, 'tip', Tip), 'one input is not enough');
  Expect(SetInput(Eng, 'food', 2), 'food set');
  Expect(EvalOutput(Eng, 'tip', Tip), 'tip evaluates');
  ExpectNear(Tip, 5.5586, 1e-4, 'tipper 1, 2');
  Expect(SetInput(Eng, 'service', 3), 'service 3');
  Expect(SetInput(Eng, 'food', 5), 'food 5');
  Expect(EvalOutput(Eng, 'tip', Tip), 'tipper 3, 5 evaluates');
  ExpectNear(Tip, 12.2184, 1e-4, 'tipper 3, 5');
  Expect(SetInput(Eng, 'service', 2), 'service 2');
  Expect(SetInput(Eng, 'food', 7), 'food 7');
  Expect(EvalOutput(Eng, 'tip', Tip), 'tipper 2, 7 evaluates');
  ExpectNear(Tip, 7.7885, 1e-4, 'tipper 2, 7');
  Expect(SetInput(Eng, 'service', 3), 'service 3 again');
  Expect(SetInput(Eng, 'food', 1), 'food 1');
  Expect(EvalOutput(Eng, 'tip', Tip), 'tipper 3, 1 evaluates');
  ExpectNear(Tip, 8.9547, 1e-4, 'tipper 3, 1');
  Expect(not SetInput(Eng, 'mood', 1), 'unknown input');
  Expect(not EvalOutput(Eng, 'mood', Tip), 'unknown output');

  Expect(LoadFuzzyBody(Eng,
    'defuzz meanmax' + LineEnding +
    'samples 101' + LineEnding +
    'input x 0 10' + LineEnding +
    'term on triangle 0 0 10' + LineEnding +
    'output y 0 10' + LineEnding +
    'term peak triangle 0 10 10' + LineEnding +
    'rule if x is on then y is peak' + LineEnding, Error), Error);
  Expect(Eng.Defuzz = dfMeanOfMax, 'meanmax parsed');
  Expect(Eng.AndOp = aoMin, 'default and is min');
  Expect(Eng.OrOp = ooMax, 'default or is max');
  Expect(Eng.Imply = imMin, 'default imply is min');
  Expect(Eng.Agg = agMax, 'default agg is max');
  Expect(SetInput(Eng, 'x', 0), 'full fire');
  Eng.Defuzz := dfCentroid;
  Expect(EvalOutput(Eng, 'y', Tip), 'centroid evaluates');
  ExpectNear(Tip, 6.7, 1e-9, 'right triangle centroid');
  Eng.Defuzz := dfMeanOfMax;
  Expect(EvalOutput(Eng, 'y', Tip), 'mean of max evaluates');
  ExpectNear(Tip, 10, 1e-12, 'right triangle mean of max');

  Expect(LoadFuzzyBody(Eng,
    'samples 3' + LineEnding +
    'imply product' + LineEnding +
    'input x 0 10' + LineEnding +
    'term half triangle 0 0 10' + LineEnding +
    'output y 0 10' + LineEnding +
    'term peak triangle 0 10 10' + LineEnding +
    'rule if x is half then y is peak' + LineEnding, Error), Error);
  Expect(Eng.Imply = imProduct, 'imply product parsed');
  Expect(Eng.Defuzz = dfCentroid, 'default defuzz is centroid');
  Expect(SetInput(Eng, 'x', 5), 'half fire');
  Eng.Imply := imMin;
  Expect(EvalOutput(Eng, 'y', Tip), 'min implication evaluates');
  ExpectNear(Tip, 7.5, 1e-12, 'min implication');
  Eng.Imply := imProduct;
  Expect(EvalOutput(Eng, 'y', Tip), 'product implication evaluates');
  ExpectNear(Tip, 25 / 3, 1e-12, 'product implication');

  { Five samples. Lo fires fully and hi is clipped to 0.5.
    Max centroid is 105/26. Prosum centroid is 495/118. }
  Expect(LoadFuzzyBody(Eng,
    'samples 5' + LineEnding +
    'agg prosum' + LineEnding +
    'input x 0 10' + LineEnding +
    'term on triangle 0 0 10' + LineEnding +
    'output y 0 10' + LineEnding +
    'term lo triangle 0 0 10' + LineEnding +
    'term hi triangle 0 10 10' + LineEnding +
    'rule if x is on then y is lo' + LineEnding +
    'rule if x is on then y is hi weight 0.5' + LineEnding, Error), Error);
  Expect(Eng.Agg = agProsum, 'agg prosum parsed');
  Expect(SetInput(Eng, 'x', 0), 'agg full fire');
  Eng.Agg := agMax;
  Expect(EvalOutput(Eng, 'y', Tip), 'max aggregation evaluates');
  ExpectNear(Tip, 105 / 26, 1e-9, 'max aggregation');
  Eng.Agg := agProsum;
  Expect(EvalOutput(Eng, 'y', Tip), 'prosum aggregation evaluates');
  ExpectNear(Tip, 495 / 118, 1e-9, 'prosum aggregation');

  Expect(LoadFuzzyBody(Eng,
    'and product' + LineEnding +
    'defuzz average' + LineEnding +
    'input x 0 10' + LineEnding +
    'term mid triangle 0 5 10' + LineEnding +
    'input y 0 10' + LineEnding +
    'term mid triangle 0 5 10' + LineEnding +
    'output z 0 10' + LineEnding +
    'term hi constant 10' + LineEnding +
    'term lo constant 0' + LineEnding +
    'rule if x is mid and y is mid then z is hi' + LineEnding +
    'rule if x is mid then z is lo' + LineEnding, Error), Error);
  Expect(Eng.AndOp = aoProduct, 'and product parsed');
  Expect(Eng.Kind = infSugeno, 'constants are sugeno');
  Expect(SetInput(Eng, 'x', 2.5), 'and x');
  Expect(SetInput(Eng, 'y', 2.5), 'and y');
  Eng.AndOp := aoMin;
  Expect(EvalOutput(Eng, 'z', Tip), 'min and evaluates');
  ExpectNear(Tip, 5, 1e-12, 'min and');
  Eng.AndOp := aoProduct;
  Expect(EvalOutput(Eng, 'z', Tip), 'product and evaluates');
  ExpectNear(Tip, 10 / 3, 1e-12, 'product and');

  Expect(LoadFuzzyBody(Eng,
    'or prosum' + LineEnding +
    'defuzz average' + LineEnding +
    'input x 0 10' + LineEnding +
    'term lo triangle 0 0 10' + LineEnding +
    'term hi triangle 0 10 10' + LineEnding +
    'output z 0 10' + LineEnding +
    'term ten constant 10' + LineEnding +
    'term zero constant 0' + LineEnding +
    'rule if x is lo or x is hi then z is ten' + LineEnding +
    'rule if x is lo then z is zero' + LineEnding, Error), Error);
  Expect(Eng.OrOp = ooProsum, 'or prosum parsed');
  Expect(SetInput(Eng, 'x', 5), 'or midpoint');
  Eng.OrOp := ooMax;
  Expect(EvalOutput(Eng, 'z', Tip), 'max or evaluates');
  ExpectNear(Tip, 5, 1e-12, 'max or');
  Eng.OrOp := ooProsum;
  Expect(EvalOutput(Eng, 'z', Tip), 'prosum or evaluates');
  ExpectNear(Tip, 6, 1e-12, 'prosum or');

  Expect(LoadFuzzyBody(Eng,
    'defuzz sum' + LineEnding +
    'input service 0 10' + LineEnding +
    'term mid triangle 0 5 10' + LineEnding +
    'output tip 0 30' + LineEnding +
    'term grow linear 1 service 3' + LineEnding +
    'rule if service is mid then tip is grow' + LineEnding, Error), Error);
  Expect(Eng.Kind = infSugeno, 'linear file is sugeno');
  Expect(Eng.Defuzz = dfSum, 'sum parsed');
  Expect(SetInput(Eng, 'service', 5), 'service 5');
  Expect(EvalOutput(Eng, 'tip', Tip), 'linear sum evaluates');
  ExpectNear(Tip, 16, 1e-12, 'linear consequent');
  Eng.Defuzz := dfAverage;
  Expect(EvalOutput(Eng, 'tip', Tip), 'linear average evaluates');
  ExpectNear(Tip, 16, 1e-12, 'average of one rule');
  Expect(SetInput(Eng, 'service', 0), 'service 0');
  Expect(EvalOutput(Eng, 'tip', Tip), 'nothing fired still answers');
  ExpectNear(Tip, 15, 1e-12, 'empty average is the midpoint');
  Eng.Defuzz := dfSum;
  Expect(EvalOutput(Eng, 'tip', Tip), 'empty sum still answers');
  ExpectNear(Tip, 0, 1e-12, 'empty sum is 0');

  Expect(LoadFuzzyBody(Eng,
    '# Shoulders blend two constants.' + LineEnding +
    'input x 0 10' + LineEnding +
    'term lo left 0 10' + LineEnding +
    'term hi right 0 10' + LineEnding +
    'output y 0 30' + LineEnding +
    'term small constant 5' + LineEnding +
    'term large constant 25' + LineEnding +
    'defuzz average' + LineEnding +
    'rule if x is lo then y is small' + LineEnding +
    'rule if x is hi then y is large' + LineEnding, Error), Error);
  Expect(SetInput(Eng, 'x', 0), 'shoulder left');
  Expect(EvalOutput(Eng, 'y', Tip), 'shoulder at 0 evaluates');
  ExpectNear(Tip, 5, 1e-12, 'left shoulder');
  Expect(SetInput(Eng, 'x', 10), 'shoulder right');
  Expect(EvalOutput(Eng, 'y', Tip), 'shoulder at 10 evaluates');
  ExpectNear(Tip, 25, 1e-12, 'right shoulder');
  Expect(SetInput(Eng, 'x', 5), 'shoulder mid');
  Expect(EvalOutput(Eng, 'y', Tip), 'shoulder blend evaluates');
  ExpectNear(Tip, 15, 1e-12, 'shoulder blend');

  Expect(LoadFuzzyBody(Eng,
    'defuzz average' + LineEnding +
    'input x 0 10' + LineEnding +
    'term mid triangle 0 5 10' + LineEnding +
    'output y 0 10' + LineEnding +
    'term hi constant 10' + LineEnding +
    'term lo constant 0' + LineEnding +
    'rule if x is very mid then y is hi' + LineEnding +
    'rule if x is mid then y is lo' + LineEnding, Error), Error);
  Expect(Eng.Rules[0].Atoms[0].Hedge = hgVery, 'very is stored');
  Expect(SetInput(Eng, 'x', 2.5), 'very input');
  Expect(EvalOutput(Eng, 'y', Tip), 'very evaluates');
  ExpectNear(Tip, 10 / 3, 1e-12, 'very squares the degree');

  Expect(LoadFuzzy(Eng, 'data/tipper.txt', Error), Error);
  Expect(not LoadFuzzyBody(Eng,
    'input x 0 10' + LineEnding +
    'term a flying 0 1' + LineEnding, Error), 'bad curve is refused');
  Expect(Pos('flying', Error) > 0, 'the bad word is named');
  Expect(Pos('unknown curve', Error) > 0, 'unknown curve is named');
  Expect(Pos(':2:', Error) > 0, 'the bad line is named');
  Expect(Eng.Count = 0, 'failed load clears the engine');
  Expect(Eng.RuleCount = 0, 'failed load clears the rules');

  Expect(not LoadFuzzyBody(Eng,
    'input x 0 1' + LineEnding +
    'term on triangle 0 0 1' + LineEnding +
    'output y 0 1' + LineEnding +
    'term yes triangle 0 0.5 1' + LineEnding +
    'rule if x is on then y is flying' + LineEnding, Error),
    'unknown consequent is refused');
  Expect(Pos('flying', Error) > 0, 'unknown term is named');
  Expect(Eng.Count = 0, 'unknown term clears the engine');

  Expect(not LoadFuzzyBody(Eng,
    'input x 0 1' + LineEnding +
    'input x 0 1' + LineEnding, Error), 'duplicate variable is refused');
  Expect(Pos('duplicate variable x', Error) > 0, 'duplicate names the variable');

  Expect(not LoadFuzzyBody(Eng,
    'input x 0 1' + LineEnding +
    'term on triangle 0 0 1' + LineEnding +
    'output y 0 1' + LineEnding +
    'term c constant 3' + LineEnding +
    'rule if x is on then y is c' + LineEnding, Error),
    'sugeno refuses a centroid');
  Expect(Pos('sugeno', Error) > 0, 'mismatch names sugeno');
  Expect(Eng.RuleCount = 0, 'mismatch clears the rules');

  Expect(not LoadFuzzyBody(Eng,
    'input x 0 1' + LineEnding +
    'term g gaussian 0 0' + LineEnding, Error), 'sigma is refused');
  Expect(Pos('sigma', Error) > 0, 'sigma error');

  Expect(not LoadFuzzyBody(Eng,
    'output y 0 1' + LineEnding +
    'term t triangle 0 0 1' + LineEnding +
    'input x 0 1' + LineEnding, Error), 'input after output is refused');
  Expect(Pos('after', Error) > 0, 'input after output is named');

  Expect(not LoadFuzzyBody(Eng,
    'input x 0 1' + LineEnding +
    'term t triangle 0 1 0' + LineEnding, Error), 'unordered triangle is refused');
  Expect(Pos('triangle', Error) > 0, 'triangle order is named');

  Expect(LoadFuzzy(Eng, 'data/tipper.txt', Error), Error);
  Expect(not LoadFuzzy(Eng, 'data/no-such-fuzzy.txt', Error), 'missing fuzzy file');
  Expect(Eng.Count = 0, 'missing file clears the engine');
  Expect(LoadFuzzy(Eng, 'data/tipper.txt', Error), Error);
  DeleteFile('/tmp/pascal-iso-fuzzy.txt');
end;

var
  X, Y, Cam: Integer;
begin
  Failed := 0;
  TestKnownPick;
  TestDepth;
  for X := -3 to 6 do
    for Y := -3 to 6 do
      for Cam := 0 to 2 do
        TestScreen(X, Y, Cam * 40 - 15, 20 - Cam * 25);
  TestMap;
  TestEntities;
  TestPath;
  TestItems;
  TestTalk;
  TestStory;
  TestCast;
  TestResolve;
  TestFuzzy;
  if Failed <> 0 then
  begin
    Writeln(Failed, ' failed');
    Halt(1);
  end;
  Writeln('ok');
end.
