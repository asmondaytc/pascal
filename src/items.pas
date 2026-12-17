unit Items;

{$mode objfpc}{$H+}

{ Item definitions and one fixed bag. Slots stack by id.
  Id 0 is empty. Ids are the numbers used in data/items.txt.
  The tag is the stable name used in flags (item.knife). The display
  name can change without changing a save. }

interface

const
  MAX_DEFS = 64;
  MAX_SLOTS = 16;

type
  TItemKind = (ikMisc, ikWeapon, ikArmor, ikConsumable, ikQuest);

  TItemDef = record
    Used: Boolean;
    Kind: TItemKind;
    Power: Integer;
    Tag: string;
    Name: string;
  end;

  TSlot = record
    ID: Integer;
    Count: Integer;
  end;

  TInventory = record
    Slots: array[0..MAX_SLOTS - 1] of TSlot;
  end;

  TCatalog = record
    Defs: array[1..MAX_DEFS] of TItemDef;
  end;

procedure ClearCatalog(var Cat: TCatalog);
function LoadCatalog(var Cat: TCatalog; const FileName: string; out Error: string): Boolean;
function DefOf(const Cat: TCatalog; ID: Integer): TItemDef;
function FindItem(const Cat: TCatalog; const Tag: string): Integer;

procedure ClearInventory(var Inv: TInventory);
function GiveItem(var Inv: TInventory; ID, Count: Integer): Boolean;
function TakeItem(var Inv: TInventory; ID, Count: Integer): Boolean;
function CountOf(const Inv: TInventory; ID: Integer): Integer;
function HasItem(const Inv: TInventory; ID, Count: Integer): Boolean;
function FilledSlots(const Inv: TInventory): Integer;

implementation

uses
  SysUtils;

procedure ClearCatalog(var Cat: TCatalog);
var
  I: Integer;
begin
  for I := 1 to MAX_DEFS do
  begin
    Cat.Defs[I].Used := False;
    Cat.Defs[I].Kind := ikMisc;
    Cat.Defs[I].Power := 0;
    Cat.Defs[I].Tag := '';
    Cat.Defs[I].Name := '';
  end;
end;

function DefOf(const Cat: TCatalog; ID: Integer): TItemDef;
begin
  if (ID >= 1) and (ID <= MAX_DEFS) and Cat.Defs[ID].Used then
    Result := Cat.Defs[ID]
  else
  begin
    Result.Used := False;
    Result.Kind := ikMisc;
    Result.Power := 0;
    Result.Tag := '';
    Result.Name := 'item';
  end;
end;

function FindItem(const Cat: TCatalog; const Tag: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 1 to MAX_DEFS do
    if Cat.Defs[I].Used and (CompareText(Cat.Defs[I].Tag, Tag) = 0) then
      Exit(I);
end;

function KindFromWord(const S: string; out Kind: TItemKind): Boolean;
begin
  Result := True;
  if S = 'weapon' then
    Kind := ikWeapon
  else if S = 'armor' then
    Kind := ikArmor
  else if S = 'consumable' then
    Kind := ikConsumable
  else if S = 'quest' then
    Kind := ikQuest
  else if S = 'misc' then
    Kind := ikMisc
  else
    Result := False;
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

function LoadCatalog(var Cat: TCatalog; const FileName: string; out Error: string): Boolean;
var
  F: Text;
  Line, Word, Name: string;
  ID, IDCheck, Power, Row: Integer;
  Kind: TItemKind;
begin
  Result := False;
  Error := '';
  ClearCatalog(Cat);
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
      ID := StrToIntDef(Word, 0);
      Word := NextWord(Line);
      if not KindFromWord(Word, Kind) or (ID < 1) or (ID > MAX_DEFS) then
      begin
        Error := FileName + ':' + IntToStr(Row) + ': bad item line';
        Exit;
      end;
      Word := NextWord(Line);
      Power := StrToIntDef(Word, -1);
      Word := NextWord(Line);
      Name := Trim(Line);
      if (Power < 0) or (Word = '') or (Name = '') then
      begin
        Error := FileName + ':' + IntToStr(Row) + ': bad item line';
        Exit;
      end;
      for IDCheck := 1 to MAX_DEFS do
        if Cat.Defs[IDCheck].Used and (CompareText(Cat.Defs[IDCheck].Tag, Word) = 0) then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': duplicate tag ' + Word;
          Exit;
        end;
      Cat.Defs[ID].Used := True;
      Cat.Defs[ID].Kind := Kind;
      Cat.Defs[ID].Power := Power;
      Cat.Defs[ID].Tag := Word;
      Cat.Defs[ID].Name := Name;
    end;
  finally
    Close(F);
  end;
  Result := True;
end;

procedure ClearInventory(var Inv: TInventory);
var
  I: Integer;
begin
  for I := 0 to MAX_SLOTS - 1 do
  begin
    Inv.Slots[I].ID := 0;
    Inv.Slots[I].Count := 0;
  end;
end;

function GiveItem(var Inv: TInventory; ID, Count: Integer): Boolean;
var
  I, Empty: Integer;
begin
  Result := False;
  if (ID < 1) or (Count < 1) then
    Exit;
  Empty := -1;
  for I := 0 to MAX_SLOTS - 1 do
  begin
    if Inv.Slots[I].ID = ID then
    begin
      Inc(Inv.Slots[I].Count, Count);
      Exit(True);
    end;
    if (Empty < 0) and (Inv.Slots[I].ID = 0) then
      Empty := I;
  end;
  if Empty < 0 then
    Exit;
  Inv.Slots[Empty].ID := ID;
  Inv.Slots[Empty].Count := Count;
  Result := True;
end;

function CountOf(const Inv: TInventory; ID: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to MAX_SLOTS - 1 do
    if Inv.Slots[I].ID = ID then
      Inc(Result, Inv.Slots[I].Count);
end;

function HasItem(const Inv: TInventory; ID, Count: Integer): Boolean;
begin
  Result := (Count > 0) and (CountOf(Inv, ID) >= Count);
end;

function TakeItem(var Inv: TInventory; ID, Count: Integer): Boolean;
var
  I, N: Integer;
begin
  if not HasItem(Inv, ID, Count) then
    Exit(False);
  for I := 0 to MAX_SLOTS - 1 do
    if (Inv.Slots[I].ID = ID) and (Count > 0) then
    begin
      N := Inv.Slots[I].Count;
      if N > Count then
      begin
        Inv.Slots[I].Count := N - Count;
        Count := 0;
      end
      else
      begin
        Dec(Count, N);
        Inv.Slots[I].ID := 0;
        Inv.Slots[I].Count := 0;
      end;
    end;
  Result := True;
end;

function FilledSlots(const Inv: TInventory): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to MAX_SLOTS - 1 do
    if Inv.Slots[I].ID <> 0 then
      Inc(Result);
end;

end.
