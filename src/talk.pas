unit Talk;

{$mode objfpc}{$H+}

{ Dialogue nodes loaded from a text file.

  @node.id Speaker name
  Body text, one or more lines, joined with spaces.
  > Choice text | next-node-id
  > Choice text | next-node-id | has 3
  > Choice text | next-node-id | flag road.open

  next-node-id "end" closes the conversation.
  "has N" hides the choice until item N is carried or equipped.
  "flag name" hides it until that flag is set. }

interface

const
  MAX_NODES = 48;
  MAX_CHOICES = 4;

type
  TChoice = record
    Text: string;
    NextID: string;
    NeedItem: Integer;
    NeedFlag: string;
  end;

  TNode = record
    ID: string;
    Speaker: string;
    Text: string;
    ChoiceCount: Integer;
    Choices: array[0..MAX_CHOICES - 1] of TChoice;
  end;

  TBook = record
    Count: Integer;
    Nodes: array[0..MAX_NODES - 1] of TNode;
  end;

procedure ClearBook(var Book: TBook);
function FindNode(const Book: TBook; const ID: string): Integer;
function LoadBook(var Book: TBook; const FileName: string; out Error: string): Boolean;

implementation

uses
  SysUtils;

procedure ClearBook(var Book: TBook);
var
  I, C: Integer;
begin
  Book.Count := 0;
  for I := 0 to MAX_NODES - 1 do
  begin
    Book.Nodes[I].ID := '';
    Book.Nodes[I].Speaker := '';
    Book.Nodes[I].Text := '';
    Book.Nodes[I].ChoiceCount := 0;
    for C := 0 to MAX_CHOICES - 1 do
    begin
      Book.Nodes[I].Choices[C].Text := '';
      Book.Nodes[I].Choices[C].NextID := '';
      Book.Nodes[I].Choices[C].NeedItem := 0;
      Book.Nodes[I].Choices[C].NeedFlag := '';
    end;
  end;
end;

function FindNode(const Book: TBook; const ID: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Book.Count - 1 do
    if Book.Nodes[I].ID = ID then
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

function NextField(var S: string): string;
var
  P: Integer;
begin
  P := Pos('|', S);
  if P = 0 then
  begin
    Result := Trim(S);
    S := '';
  end
  else
  begin
    Result := Trim(Copy(S, 1, P - 1));
    S := Copy(S, P + 1, MaxInt);
  end;
end;

function LoadBook(var Book: TBook; const FileName: string; out Error: string): Boolean;
var
  F: Text;
  Line, Rest, ID, Speaker, Field, Word: string;
  Current, Row, Need: Integer;
begin
  Result := False;
  Error := '';
  ClearBook(Book);
  Current := -1;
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

      if Line[1] = '@' then
      begin
        if Book.Count >= MAX_NODES then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': too many nodes';
          Exit;
        end;
        Rest := Trim(Copy(Line, 2, MaxInt));
        ID := NextWord(Rest);
        Speaker := Trim(Rest);
        if ID = '' then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': missing node id';
          Exit;
        end;
        if FindNode(Book, ID) >= 0 then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': duplicate node ' + ID;
          Exit;
        end;
        if Speaker = '' then
          Speaker := ID;
        Current := Book.Count;
        Book.Nodes[Current].ID := ID;
        Book.Nodes[Current].Speaker := Speaker;
        Inc(Book.Count);
      end
      else if Line[1] = '>' then
      begin
        if Current < 0 then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': choice before a node';
          Exit;
        end;
        if Book.Nodes[Current].ChoiceCount >= MAX_CHOICES then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': too many choices';
          Exit;
        end;
        Rest := Trim(Copy(Line, 2, MaxInt));
        Field := NextField(Rest);
        if (Field = '') or (Trim(Rest) = '') then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': choice needs text | next';
          Exit;
        end;
        with Book.Nodes[Current].Choices[Book.Nodes[Current].ChoiceCount] do
        begin
          Text := Field;
          NextID := NextField(Rest);
          NeedItem := 0;
          NeedFlag := '';
          Field := Trim(Rest);
          if Field <> '' then
          begin
            Word := NextWord(Field);
            if CompareText(Word, 'has') = 0 then
            begin
              Need := StrToIntDef(Trim(Field), 0);
              if (Need < 1) or (Trim(Field) = '') then
              begin
                Error := FileName + ':' + IntToStr(Row) + ': bad item id';
                Exit;
              end;
              if Pos(' ', Trim(Field)) > 0 then
              begin
                Error := FileName + ':' + IntToStr(Row) + ': bad item id';
                Exit;
              end;
              NeedItem := Need;
            end
            else if CompareText(Word, 'flag') = 0 then
            begin
              Field := Trim(Field);
              if (Field = '') or (Pos(' ', Field) > 0) then
              begin
                Error := FileName + ':' + IntToStr(Row) + ': bad flag';
                Exit;
              end;
              NeedFlag := Field;
            end
            else
            begin
              Error := FileName + ':' + IntToStr(Row) + ': expected "has N" or "flag name"';
              Exit;
            end;
          end;
        end;
        Inc(Book.Nodes[Current].ChoiceCount);
      end
      else
      begin
        if Current < 0 then
        begin
          Error := FileName + ':' + IntToStr(Row) + ': text before a node';
          Exit;
        end;
        if Book.Nodes[Current].Text = '' then
          Book.Nodes[Current].Text := Line
        else
          Book.Nodes[Current].Text := Book.Nodes[Current].Text + ' ' + Line;
      end;
    end;
  finally
    Close(F);
  end;
  Result := True;
end;

end.
