unit Entity;

{$mode objfpc}{$H+}

{ Fixed table of actors and pickups. Slots stay put when an entry is
  removed, so an index remains valid until that slot is reused. }

interface

const
  MAX_ENTITIES = 256;

type
  TEntityType = (etPlayer, etNPC, etItem, etTrigger);

  TEntity = record
    Active: Boolean;
    Kind: TEntityType;
    WorldX, WorldY: Integer;
    SpriteID: Integer;
    Name: string;
    Tag: string;
    TalkID: string;
    ItemID: Integer;
    HP, MaxHP: Integer;
    Attack: Integer;
    Hostile: Boolean;
  end;

  TEntityList = record
    Count: Integer;
    Items: array[0..MAX_ENTITIES - 1] of TEntity;
  end;

procedure ClearEntities(var List: TEntityList);
function AddEntity(var List: TEntityList; Kind: TEntityType; X, Y, Sprite: Integer): Integer;
procedure RemoveEntity(var List: TEntityList; Index: Integer);
function FindPlayer(const List: TEntityList): Integer;
function EntityAt(const List: TEntityList; X, Y: Integer): Integer;

implementation

procedure ClearEntities(var List: TEntityList);
var
  I: Integer;
begin
  List.Count := 0;
  for I := 0 to MAX_ENTITIES - 1 do
  begin
    List.Items[I].Active := False;
    List.Items[I].Name := '';
    List.Items[I].Tag := '';
    List.Items[I].TalkID := '';
    List.Items[I].ItemID := 0;
    List.Items[I].HP := 0;
    List.Items[I].MaxHP := 0;
    List.Items[I].Attack := 0;
    List.Items[I].Hostile := False;
  end;
end;

function AddEntity(var List: TEntityList; Kind: TEntityType; X, Y, Sprite: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to MAX_ENTITIES - 1 do
    if not List.Items[I].Active then
    begin
      List.Items[I].Active := True;
      List.Items[I].Kind := Kind;
      List.Items[I].WorldX := X;
      List.Items[I].WorldY := Y;
      List.Items[I].SpriteID := Sprite;
      List.Items[I].Name := '';
      List.Items[I].Tag := '';
      List.Items[I].TalkID := '';
      List.Items[I].ItemID := 0;
      List.Items[I].HP := 0;
      List.Items[I].MaxHP := 0;
      List.Items[I].Attack := 0;
      List.Items[I].Hostile := False;
      if I >= List.Count then
        List.Count := I + 1;
      Exit(I);
    end;
end;

procedure RemoveEntity(var List: TEntityList; Index: Integer);
begin
  if (Index >= 0) and (Index < MAX_ENTITIES) then
    List.Items[Index].Active := False;
end;

function FindPlayer(const List: TEntityList): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to List.Count - 1 do
    if List.Items[I].Active and (List.Items[I].Kind = etPlayer) then
      Exit(I);
end;

function EntityAt(const List: TEntityList; X, Y: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to List.Count - 1 do
    if List.Items[I].Active and (List.Items[I].WorldX = X) and
       (List.Items[I].WorldY = Y) then
      Exit(I);
end;

end.
