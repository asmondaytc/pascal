unit Fuzzy;

{$mode objfpc}{$H+}

{ Mamdani and Sugeno inference from a data file.

  A curve is a triangle, a trapezoid, a Gaussian, a sigmoid, or a shoulder.
  Gaussian parameters are the center, then the sigma. One hedge may sit on
  an atom: not, very, somewhat. And is min or product. Or is max or the
  probabilistic sum. Chains fold from the left.

  A Mamdani rule clips or scales its output curve. The curves merge
  pointwise. The discrete centroid or the mean of the maxima then picks
  the result. The sample count is inclusive. 101 points is the MATLAB grid.
  A Sugeno consequent is a constant, or a constant plus input coefficients.
  Weighted average or weighted sum combines the fired consequents.

  Nothing fired: centroid, mean of max, and weighted average return the
  middle of the output range. A weighted sum of nothing is 0. Inputs are
  used as given. Rules name terms already declared. Output terms are shapes
  or they are crisp, and the defuzz line has to match. Inputs are declared
  before outputs.

  The result is a number a later check can use as a difficulty or a factor.
  This unit draws no roll.

  input service 0 10
    term poor gaussian 0 1.5
    term mid triangle 0 5 10
  output tip 0 30
    term cheap triangle 0 5 10
    term grow linear 1 service 3
  rule if service is very poor or service is mid then tip is cheap
  rule if service is mid then tip is grow weight 0.5
  and min
  or max
  imply min
  agg max
  defuzz centroid
  samples 101

  linear is the constant plus one coefficient per named input: 1 + 3 * service.
  A line whose first word is ; or # is a comment. }

interface

const
  MAX_VARS = 8;
  MAX_TERMS = 8;
  MAX_RULES = 32;
  MAX_ATOMS = 8;
  MAX_SAMPLES = 401;
  DEFAULT_SAMPLES = 101;

type
  TTermKind = (
    tkTriangle, tkTrapezoid, tkGaussian, tkSigmoid, tkLeft, tkRight,
    tkConstant, tkLinear
  );
  THedge = (hgNone, hgNot, hgVery, hgSomewhat);
  TAndOp = (aoMin, aoProduct);
  TOrOp = (ooMax, ooProsum);
  TImply = (imMin, imProduct);
  TAgg = (agMax, agProsum);
  TDefuzz = (dfCentroid, dfMeanOfMax, dfAverage, dfSum);
  TInfer = (infNone, infMamdani, infSugeno);

  TTerm = record
    Name: string;
    Kind: TTermKind;
    A, B, C, D: Double;
    Coeff: array[0..MAX_VARS - 1] of Double;
  end;

  TVar = record
    Name: string;
    Lo, Hi: Double;
    IsOutput: Boolean;
    Count: Integer;
    Terms: array[0..MAX_TERMS - 1] of TTerm;
  end;

  { OrNext joins this atom to the next one with Or. Otherwise the join is And. }
  TAtom = record
    VarIndex: Integer;
    TermIndex: Integer;
    Hedge: THedge;
    OrNext: Boolean;
  end;

  TRule = record
    Count: Integer;
    Atoms: array[0..MAX_ATOMS - 1] of TAtom;
    OutIndex: Integer;
    OutTerm: Integer;
    Weight: Double;
  end;

  TFuzzy = record
    Count: Integer;
    Inputs: Integer;
    Outputs: Integer;
    Vars: array[0..MAX_VARS - 1] of TVar;
    RuleCount: Integer;
    Rules: array[0..MAX_RULES - 1] of TRule;
    Values: array[0..MAX_VARS - 1] of Double;
    Given: array[0..MAX_VARS - 1] of Boolean;
    AndOp: TAndOp;
    OrOp: TOrOp;
    Imply: TImply;
    Agg: TAgg;
    Defuzz: TDefuzz;
    Samples: Integer;
    Kind: TInfer;
  end;

procedure ClearFuzzy(var Engine: TFuzzy);
function LoadFuzzy(var Engine: TFuzzy; const FileName: string; out Error: string): Boolean;
function SetInput(var Engine: TFuzzy; const Name: string; Value: Double): Boolean;
function EvalOutput(const Engine: TFuzzy; const Name: string; out Value: Double): Boolean;
function TermMembership(const Term: TTerm; X: Double): Double;
function HedgeOf(Hedge: THedge; Mu: Double): Double;

implementation

uses
  SysUtils;

const
  PEAK_EPS = 1e-12;
  SIGMOID_LIMIT = 60;

function Same(const A, B: string): Boolean;
begin
  Result := CompareText(A, B) = 0;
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

function FindVar(const Engine: TFuzzy; const Name: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Engine.Count - 1 do
    if Same(Engine.Vars[I].Name, Name) then
      Exit(I);
end;

function FindTerm(const Variable: TVar; const Name: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to Variable.Count - 1 do
    if Same(Variable.Terms[I].Name, Name) then
      Exit(I);
end;

{ Feet are open when the slope has width. A zero-width side is a shoulder,
  and the plateau test includes that point. }
function Trapezoid(A, B, C, D, X: Double): Double;
begin
  Result := 0;
  if (X < A) or (X > D) then
    Exit;
  if (X >= B) and (X <= C) then
    Exit(1);
  if (X > A) and (X < B) and (B > A) then
    Exit((X - A) / (B - A));
  if (X > C) and (X < D) and (D > C) then
    Exit((D - X) / (D - C));
end;

function TermMembership(const Term: TTerm; X: Double): Double;
var
  Z, Exponent: Double;
begin
  case Term.Kind of
    tkTriangle:
      Result := Trapezoid(Term.A, Term.B, Term.B, Term.C, X);
    tkTrapezoid:
      Result := Trapezoid(Term.A, Term.B, Term.C, Term.D, X);
    tkGaussian:
      if Term.B = 0 then
        Result := 0
      else
      begin
        Z := (X - Term.A) / Term.B;
        Result := Exp(-0.5 * Z * Z);
      end;
    tkSigmoid:
      begin
        Exponent := -Term.B * (X - Term.A);
        if Exponent > SIGMOID_LIMIT then
          Exponent := SIGMOID_LIMIT
        else if Exponent < -SIGMOID_LIMIT then
          Exponent := -SIGMOID_LIMIT;
        Result := 1 / (1 + Exp(Exponent));
      end;
    tkLeft:
      if Term.B <= Term.A then
        Result := 0
      else if X <= Term.A then
        Result := 1
      else if X >= Term.B then
        Result := 0
      else
        Result := (Term.B - X) / (Term.B - Term.A);
    tkRight:
      if Term.B <= Term.A then
        Result := 0
      else if X <= Term.A then
        Result := 0
      else if X >= Term.B then
        Result := 1
      else
        Result := (X - Term.A) / (Term.B - Term.A);
    tkConstant, tkLinear:
      Result := 0;
  end;
end;

function HedgeOf(Hedge: THedge; Mu: Double): Double;
begin
  case Hedge of
    hgNot:
      Result := 1 - Mu;
    hgVery:
      Result := Mu * Mu;
    hgSomewhat:
      Result := Sqrt(Mu);
    hgNone:
      Result := Mu;
  end;
end;

function AtomDegree(const Engine: TFuzzy; const Atom: TAtom): Double;
begin
  Result := HedgeOf(Atom.Hedge, TermMembership(
    Engine.Vars[Atom.VarIndex].Terms[Atom.TermIndex],
    Engine.Values[Atom.VarIndex]));
end;

function Firing(const Engine: TFuzzy; const Rule: TRule): Double;
var
  I: Integer;
  Mu: Double;
begin
  if Rule.Count < 1 then
    Exit(0);
  Result := AtomDegree(Engine, Rule.Atoms[0]);
  for I := 1 to Rule.Count - 1 do
  begin
    Mu := AtomDegree(Engine, Rule.Atoms[I]);
    if Rule.Atoms[I - 1].OrNext then
    begin
      if Engine.OrOp = ooProsum then
        Result := Result + Mu - Result * Mu
      else if Mu > Result then
        Result := Mu;
    end
    else
    begin
      if Engine.AndOp = aoProduct then
        Result := Result * Mu
      else if Mu < Result then
        Result := Mu;
    end;
  end;
  Result := Result * Rule.Weight;
  if Result < 0 then
    Result := 0
  else if Result > 1 then
    Result := 1;
end;

function Middle(const Engine: TFuzzy; OutIndex: Integer): Double;
begin
  Result := (Engine.Vars[OutIndex].Lo + Engine.Vars[OutIndex].Hi) / 2;
end;

function EvalShape(const Engine: TFuzzy; OutIndex: Integer): Double;
var
  Xs, Mu: array[0..MAX_SAMPLES - 1] of Double;
  N, I, R, Hits: Integer;
  Span, W, Degree, Sum, SumX, Peak: Double;
  Term: TTerm;
begin
  N := Engine.Samples;
  Span := Engine.Vars[OutIndex].Hi - Engine.Vars[OutIndex].Lo;
  for I := 0 to N - 1 do
  begin
    Xs[I] := Engine.Vars[OutIndex].Lo + Span * I / (N - 1);
    Mu[I] := 0;
  end;
  for R := 0 to Engine.RuleCount - 1 do
  begin
    if Engine.Rules[R].OutIndex <> OutIndex then
      Continue;
    W := Firing(Engine, Engine.Rules[R]);
    if W <= 0 then
      Continue;
    Term := Engine.Vars[OutIndex].Terms[Engine.Rules[R].OutTerm];
    for I := 0 to N - 1 do
    begin
      Degree := TermMembership(Term, Xs[I]);
      if Engine.Imply = imProduct then
        Degree := Degree * W
      else if Degree > W then
        Degree := W;
      if Engine.Agg = agProsum then
        Mu[I] := Mu[I] + Degree - Mu[I] * Degree
      else if Degree > Mu[I] then
        Mu[I] := Degree;
    end;
  end;
  if Engine.Defuzz = dfMeanOfMax then
  begin
    Peak := 0;
    for I := 0 to N - 1 do
      if Mu[I] > Peak then
        Peak := Mu[I];
    if Peak <= 0 then
      Exit(Middle(Engine, OutIndex));
    Sum := 0;
    Hits := 0;
    for I := 0 to N - 1 do
      if Abs(Mu[I] - Peak) <= PEAK_EPS then
      begin
        Sum := Sum + Xs[I];
        Inc(Hits);
      end;
    Exit(Sum / Hits);
  end;
  Sum := 0;
  SumX := 0;
  for I := 0 to N - 1 do
  begin
    Sum := Sum + Mu[I];
    SumX := SumX + Xs[I] * Mu[I];
  end;
  if Sum <= 0 then
    Result := Middle(Engine, OutIndex)
  else
    Result := SumX / Sum;
end;

function Consequent(const Engine: TFuzzy; OutIndex, TermIndex: Integer): Double;
var
  I: Integer;
begin
  if Engine.Vars[OutIndex].Terms[TermIndex].Kind = tkConstant then
    Exit(Engine.Vars[OutIndex].Terms[TermIndex].A);
  Result := Engine.Vars[OutIndex].Terms[TermIndex].A;
  for I := 0 to Engine.Count - 1 do
    Result := Result + Engine.Vars[OutIndex].Terms[TermIndex].Coeff[I] * Engine.Values[I];
end;

function EvalSugeno(const Engine: TFuzzy; OutIndex: Integer): Double;
var
  R: Integer;
  W, SumW, SumWZ: Double;
begin
  SumW := 0;
  SumWZ := 0;
  for R := 0 to Engine.RuleCount - 1 do
  begin
    if Engine.Rules[R].OutIndex <> OutIndex then
      Continue;
    W := Firing(Engine, Engine.Rules[R]);
    if W <= 0 then
      Continue;
    SumW := SumW + W;
    SumWZ := SumWZ + W * Consequent(Engine, OutIndex, Engine.Rules[R].OutTerm);
  end;
  if SumW <= 0 then
  begin
    if Engine.Defuzz = dfSum then
      Result := 0
    else
      Result := Middle(Engine, OutIndex);
  end
  else if Engine.Defuzz = dfSum then
    Result := SumWZ
  else
    Result := SumWZ / SumW;
end;

procedure ClearFuzzy(var Engine: TFuzzy);
var
  I, J, K: Integer;
begin
  Engine.AndOp := aoMin;
  Engine.OrOp := ooMax;
  Engine.Imply := imMin;
  Engine.Agg := agMax;
  Engine.Defuzz := dfCentroid;
  Engine.Samples := DEFAULT_SAMPLES;
  Engine.Kind := infNone;
  Engine.Count := 0;
  Engine.Inputs := 0;
  Engine.Outputs := 0;
  Engine.RuleCount := 0;
  for I := 0 to MAX_VARS - 1 do
  begin
    Engine.Values[I] := 0;
    Engine.Given[I] := False;
    Engine.Vars[I].Name := '';
    Engine.Vars[I].Lo := 0;
    Engine.Vars[I].Hi := 0;
    Engine.Vars[I].IsOutput := False;
    Engine.Vars[I].Count := 0;
    for J := 0 to MAX_TERMS - 1 do
    begin
      Engine.Vars[I].Terms[J].Name := '';
      Engine.Vars[I].Terms[J].Kind := tkTriangle;
      Engine.Vars[I].Terms[J].A := 0;
      Engine.Vars[I].Terms[J].B := 0;
      Engine.Vars[I].Terms[J].C := 0;
      Engine.Vars[I].Terms[J].D := 0;
      for K := 0 to MAX_VARS - 1 do
        Engine.Vars[I].Terms[J].Coeff[K] := 0;
    end;
  end;
  for I := 0 to MAX_RULES - 1 do
  begin
    Engine.Rules[I].Count := 0;
    Engine.Rules[I].OutIndex := 0;
    Engine.Rules[I].OutTerm := 0;
    Engine.Rules[I].Weight := 1;
  end;
end;

function SetInput(var Engine: TFuzzy; const Name: string; Value: Double): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to Engine.Inputs - 1 do
    if Same(Engine.Vars[I].Name, Name) then
    begin
      Engine.Values[I] := Value;
      Engine.Given[I] := True;
      Exit(True);
    end;
end;

function EvalOutput(const Engine: TFuzzy; const Name: string; out Value: Double): Boolean;
var
  I, OutIndex: Integer;
begin
  Result := False;
  Value := 0;
  OutIndex := -1;
  for I := 0 to Engine.Count - 1 do
    if Engine.Vars[I].IsOutput and Same(Engine.Vars[I].Name, Name) then
      OutIndex := I;
  if OutIndex < 0 then
    Exit;
  for I := 0 to Engine.Inputs - 1 do
    if not Engine.Given[I] then
      Exit;
  if Engine.Defuzz in [dfCentroid, dfMeanOfMax] then
  begin
    if (Engine.Samples < 2) or (Engine.Samples > MAX_SAMPLES) then
      Exit;
    Value := EvalShape(Engine, OutIndex);
  end
  else
    Value := EvalSugeno(Engine, OutIndex);
  Result := True;
end;

function LoadFuzzy(var Engine: TFuzzy; const FileName: string; out Error: string): Boolean;
var
  F: Text;
  Line, Word: string;
  Row, Cur: Integer;
  SampleValue: Double;
  FS: TFormatSettings;

  function Fail(const Msg: string): Boolean;
  begin
    Error := FileName + ':' + IntToStr(Row) + ': ' + Msg;
    ClearFuzzy(Engine);
    Result := False;
  end;

  function TakeNumber(var S: string; out Value: Double): Boolean;
  var
    W: string;
  begin
    Result := False;
    W := NextWord(S);
    if W = '' then
      Exit(Fail('expected number'));
    if not TryStrToFloat(W, Value, FS) then
      Exit(Fail('bad number ' + W));
    Result := True;
  end;

  function TakeWeight(var S: string; out Weight: Double): Boolean;
  var
    W: string;
  begin
    Result := False;
    W := NextWord(S);
    if W = '' then
      Exit(Fail('expected number'));
    if not TryStrToFloat(W, Weight, FS) then
      Exit(Fail('bad number ' + W));
    if Weight < 0 then
      Exit(Fail('negative weight ' + W));
    Result := True;
  end;

  function CrispKind(Kind: TTermKind): Boolean;
  begin
    Result := Kind in [tkConstant, tkLinear];
  end;

  function ParseVar(var S: string; IsOutput: Boolean): Boolean;
  var
    Name, Extra: string;
    Lo, Hi: Double;
    Idx: Integer;
  begin
    Result := False;
    Name := NextWord(S);
    if Name = '' then
      Exit(Fail('expected variable'));
    if FindVar(Engine, Name) >= 0 then
      Exit(Fail('duplicate variable ' + Name));
    if (not IsOutput) and (Engine.Outputs > 0) then
      Exit(Fail('input after an output'));
    if Engine.Count >= MAX_VARS then
      Exit(Fail('too many variables'));
    if not TakeNumber(S, Lo) then
      Exit;
    if not TakeNumber(S, Hi) then
      Exit;
    if Hi <= Lo then
      Exit(Fail('range must rise'));
    Extra := NextWord(S);
    if Extra <> '' then
      Exit(Fail('extra word ' + Extra));
    Idx := Engine.Count;
    Engine.Vars[Idx].Name := Name;
    Engine.Vars[Idx].Lo := Lo;
    Engine.Vars[Idx].Hi := Hi;
    Engine.Vars[Idx].IsOutput := IsOutput;
    Engine.Vars[Idx].Count := 0;
    Inc(Engine.Count);
    if IsOutput then
      Inc(Engine.Outputs)
    else
      Inc(Engine.Inputs);
    Cur := Idx;
    Result := True;
  end;

  function ParseTerm(var S: string): Boolean;
  var
    Name, KindWord, Extra, InputName: string;
    Kind: TTermKind;
    A, B, C, D, CoeffValue: Double;
    Coeff: array[0..MAX_VARS - 1] of Double;
    Seen: array[0..MAX_VARS - 1] of Boolean;
    K, Idx, Slot: Integer;
    Term: TTerm;
  begin
    Result := False;
    if Cur < 0 then
      Exit(Fail('term before a variable'));
    Name := NextWord(S);
    if Name = '' then
      Exit(Fail('expected term'));
    if FindTerm(Engine.Vars[Cur], Name) >= 0 then
      Exit(Fail('duplicate term ' + Name));
    if Engine.Vars[Cur].Count >= MAX_TERMS then
      Exit(Fail('too many terms'));
    KindWord := NextWord(S);
    if KindWord = '' then
      Exit(Fail('expected curve'));
    A := 0;
    B := 0;
    C := 0;
    D := 0;
    for K := 0 to MAX_VARS - 1 do
    begin
      Coeff[K] := 0;
      Seen[K] := False;
    end;
    if Same(KindWord, 'triangle') then
      Kind := tkTriangle
    else if Same(KindWord, 'trap') then
      Kind := tkTrapezoid
    else if Same(KindWord, 'gaussian') then
      Kind := tkGaussian
    else if Same(KindWord, 'sigmoid') then
      Kind := tkSigmoid
    else if Same(KindWord, 'left') then
      Kind := tkLeft
    else if Same(KindWord, 'right') then
      Kind := tkRight
    else if Same(KindWord, 'constant') then
      Kind := tkConstant
    else if Same(KindWord, 'linear') then
      Kind := tkLinear
    else
      Exit(Fail('unknown curve ' + KindWord));
    if Kind = tkLinear then
    begin
      if not TakeNumber(S, A) then
        Exit;
      while True do
      begin
        InputName := NextWord(S);
        if InputName = '' then
          Break;
        Extra := NextWord(S);
        if Extra = '' then
          Exit(Fail('expected coefficient'));
        if not TryStrToFloat(Extra, CoeffValue, FS) then
          Exit(Fail('bad number ' + Extra));
        Idx := FindVar(Engine, InputName);
        if Idx < 0 then
          Exit(Fail('unknown variable ' + InputName));
        if Engine.Vars[Idx].IsOutput then
          Exit(Fail('linear term names an output'));
        if Seen[Idx] then
          Exit(Fail('duplicate input ' + InputName));
        Seen[Idx] := True;
        Coeff[Idx] := CoeffValue;
      end;
    end
    else
    begin
      if Kind = tkTrapezoid then
      begin
        if not TakeNumber(S, A) then
          Exit;
        if not TakeNumber(S, B) then
          Exit;
        if not TakeNumber(S, C) then
          Exit;
        if not TakeNumber(S, D) then
          Exit;
        if (A > B) or (B > C) or (C > D) then
          Exit(Fail('trap needs a <= b <= c <= d'));
      end
      else if Kind = tkTriangle then
      begin
        if not TakeNumber(S, A) then
          Exit;
        if not TakeNumber(S, B) then
          Exit;
        if not TakeNumber(S, C) then
          Exit;
        if (A > B) or (B > C) then
          Exit(Fail('triangle needs a <= b <= c'));
      end
      else if Kind = tkConstant then
      begin
        if not TakeNumber(S, A) then
          Exit;
      end
      else
      begin
        if not TakeNumber(S, A) then
          Exit;
        if not TakeNumber(S, B) then
          Exit;
        if (Kind = tkGaussian) and (B <= 0) then
          Exit(Fail('sigma must be positive'));
        if (Kind in [tkLeft, tkRight]) and (A >= B) then
          Exit(Fail('shoulder needs a < b'));
      end;
      Extra := NextWord(S);
      if Extra <> '' then
        Exit(Fail('extra word ' + Extra));
    end;
    if not Engine.Vars[Cur].IsOutput then
    begin
      if CrispKind(Kind) then
        Exit(Fail('input term must be a curve'));
    end
    else if Engine.Kind = infNone then
    begin
      if CrispKind(Kind) then
        Engine.Kind := infSugeno
      else
        Engine.Kind := infMamdani;
    end
    else if (Engine.Kind = infSugeno) <> CrispKind(Kind) then
      Exit(Fail('mixed mamdani and sugeno terms'));
    Slot := Engine.Vars[Cur].Count;
    Term.Name := Name;
    Term.Kind := Kind;
    Term.A := A;
    Term.B := B;
    Term.C := C;
    Term.D := D;
    for K := 0 to MAX_VARS - 1 do
      Term.Coeff[K] := Coeff[K];
    Engine.Vars[Cur].Terms[Slot] := Term;
    Inc(Engine.Vars[Cur].Count);
    Result := True;
  end;

  function Connector(const Token: string): Boolean;
  begin
    Result := Same(Token, 'and') or Same(Token, 'or') or
      Same(Token, 'then') or Same(Token, 'weight');
  end;

  function HedgeNamed(const Token: string; out Hedge: THedge): Boolean;
  begin
    Hedge := hgNone;
    if Same(Token, 'not') then
      Hedge := hgNot
    else if Same(Token, 'very') then
      Hedge := hgVery
    else if Same(Token, 'somewhat') then
      Hedge := hgSomewhat
    else
      Exit(False);
    Result := True;
  end;

  function PeekWord(const S: string): string;
  var
    Rest: string;
  begin
    Rest := S;
    Result := NextWord(Rest);
  end;

  function ParseAtom(var S: string; out Atom: TAtom): Boolean;
  var
    Token: string;
    Hedge: THedge;
    Idx, TermIdx: Integer;
  begin
    Result := False;
    Atom.VarIndex := 0;
    Atom.TermIndex := 0;
    Atom.Hedge := hgNone;
    Atom.OrNext := False;
    Token := NextWord(S);
    if Token = '' then
      Exit(Fail('expected variable'));
    Idx := FindVar(Engine, Token);
    if Idx < 0 then
      Exit(Fail('unknown variable ' + Token));
    if Engine.Vars[Idx].IsOutput then
      Exit(Fail('antecedent must be an input'));
    Token := NextWord(S);
    if not Same(Token, 'is') then
      Exit(Fail('expected is'));
    Token := NextWord(S);
    if Token = '' then
      Exit(Fail('expected term'));
    if HedgeNamed(Token, Hedge) and (PeekWord(S) <> '') and (not Connector(PeekWord(S))) then
    begin
      Atom.Hedge := Hedge;
      Token := NextWord(S);
      if Token = '' then
        Exit(Fail('expected term'));
    end;
    TermIdx := FindTerm(Engine.Vars[Idx], Token);
    if TermIdx < 0 then
      Exit(Fail('unknown term ' + Token));
    Atom.VarIndex := Idx;
    Atom.TermIndex := TermIdx;
    Result := True;
  end;

  function ParseRule(var S: string): Boolean;
  var
    Rule: TRule;
    Token: string;
    PlacedWeight: Boolean;
    Idx, TermIdx: Integer;
  begin
    Result := False;
    if Engine.RuleCount >= MAX_RULES then
      Exit(Fail('too many rules'));
    Rule.Count := 0;
    Rule.Weight := 1;
    Rule.OutIndex := 0;
    Rule.OutTerm := 0;
    PlacedWeight := False;
    Token := NextWord(S);
    if Same(Token, 'weight') then
    begin
      if not TakeWeight(S, Rule.Weight) then
        Exit;
      PlacedWeight := True;
      Token := NextWord(S);
    end;
    if not Same(Token, 'if') then
      Exit(Fail('expected if'));
    while Rule.Count < MAX_ATOMS do
    begin
      if not ParseAtom(S, Rule.Atoms[Rule.Count]) then
        Exit;
      Inc(Rule.Count);
      Token := NextWord(S);
      if Same(Token, 'or') then
        Rule.Atoms[Rule.Count - 1].OrNext := True
      else if Same(Token, 'and') then
        Rule.Atoms[Rule.Count - 1].OrNext := False
      else if Same(Token, 'then') then
        Break
      else
        Exit(Fail('expected then'));
    end;
    if not Same(Token, 'then') then
      Exit(Fail('too many atoms'));
    Token := NextWord(S);
    if Token = '' then
      Exit(Fail('expected variable'));
    Idx := FindVar(Engine, Token);
    if Idx < 0 then
      Exit(Fail('unknown variable ' + Token));
    if not Engine.Vars[Idx].IsOutput then
      Exit(Fail('consequent must be an output'));
    Token := NextWord(S);
    if not Same(Token, 'is') then
      Exit(Fail('expected is'));
    Token := NextWord(S);
    if Token = '' then
      Exit(Fail('expected term'));
    TermIdx := FindTerm(Engine.Vars[Idx], Token);
    if TermIdx < 0 then
      Exit(Fail('unknown term ' + Token));
    Rule.OutIndex := Idx;
    Rule.OutTerm := TermIdx;
    Token := NextWord(S);
    if Token <> '' then
    begin
      if not Same(Token, 'weight') then
        Exit(Fail('extra word ' + Token));
      if PlacedWeight then
        Exit(Fail('weight given twice'));
      if not TakeWeight(S, Rule.Weight) then
        Exit;
      Token := NextWord(S);
      if Token <> '' then
        Exit(Fail('extra word ' + Token));
    end;
    Engine.Rules[Engine.RuleCount] := Rule;
    Inc(Engine.RuleCount);
    Result := True;
  end;

  function TakeOperand(var S: string; out Operand: string): Boolean;
  var
    Extra: string;
  begin
    Result := False;
    Operand := NextWord(S);
    if Operand = '' then
      Exit(Fail('expected operator'));
    Extra := NextWord(S);
    if Extra <> '' then
      Exit(Fail('extra word ' + Extra));
    Result := True;
  end;

begin
  Result := False;
  Error := '';
  ClearFuzzy(Engine);
  Cur := -1;
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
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
      if (Line = '') or (Line[1] = ';') or (Line[1] = '#') then
        Continue;
      Word := NextWord(Line);
      if Same(Word, 'input') then
      begin
        if not ParseVar(Line, False) then
          Exit;
      end
      else if Same(Word, 'output') then
      begin
        if not ParseVar(Line, True) then
          Exit;
      end
      else if Same(Word, 'term') then
      begin
        if not ParseTerm(Line) then
          Exit;
      end
      else if Same(Word, 'rule') then
      begin
        if not ParseRule(Line) then
          Exit;
      end
      else if Same(Word, 'and') then
      begin
        if not TakeOperand(Line, Word) then
          Exit;
        if Same(Word, 'min') then
          Engine.AndOp := aoMin
        else if Same(Word, 'product') then
          Engine.AndOp := aoProduct
        else
          Exit(Fail('unknown and op ' + Word));
      end
      else if Same(Word, 'or') then
      begin
        if not TakeOperand(Line, Word) then
          Exit;
        if Same(Word, 'max') then
          Engine.OrOp := ooMax
        else if Same(Word, 'prosum') then
          Engine.OrOp := ooProsum
        else
          Exit(Fail('unknown or op ' + Word));
      end
      else if Same(Word, 'imply') then
      begin
        if not TakeOperand(Line, Word) then
          Exit;
        if Same(Word, 'min') then
          Engine.Imply := imMin
        else if Same(Word, 'product') then
          Engine.Imply := imProduct
        else
          Exit(Fail('unknown imply op ' + Word));
      end
      else if Same(Word, 'agg') then
      begin
        if not TakeOperand(Line, Word) then
          Exit;
        if Same(Word, 'max') then
          Engine.Agg := agMax
        else if Same(Word, 'prosum') then
          Engine.Agg := agProsum
        else
          Exit(Fail('unknown agg op ' + Word));
      end
      else if Same(Word, 'defuzz') then
      begin
        if not TakeOperand(Line, Word) then
          Exit;
        if Same(Word, 'centroid') then
          Engine.Defuzz := dfCentroid
        else if Same(Word, 'meanmax') then
          Engine.Defuzz := dfMeanOfMax
        else if Same(Word, 'average') then
          Engine.Defuzz := dfAverage
        else if Same(Word, 'sum') then
          Engine.Defuzz := dfSum
        else
          Exit(Fail('unknown defuzz ' + Word));
      end
      else if Same(Word, 'samples') then
      begin
        if not TakeNumber(Line, SampleValue) then
          Exit;
        Word := NextWord(Line);
        if Word <> '' then
          Exit(Fail('extra word ' + Word));
        if (Frac(SampleValue) <> 0) or (SampleValue < 2) or
           (SampleValue > MAX_SAMPLES) then
          Exit(Fail('samples must be from 2 to 401'));
        Engine.Samples := Trunc(SampleValue);
      end
      else
        Exit(Fail('unknown word ' + Word));
    end;
    if Engine.Outputs < 1 then
      Exit(Fail('no output'));
    if Engine.Kind = infMamdani then
    begin
      if not (Engine.Defuzz in [dfCentroid, dfMeanOfMax]) then
        Exit(Fail('mamdani needs centroid or meanmax'));
    end
    else if Engine.Kind = infSugeno then
    begin
      if not (Engine.Defuzz in [dfAverage, dfSum]) then
        Exit(Fail('sugeno needs average or sum'));
    end
    else
      Exit(Fail('no output terms'));
    Result := True;
  finally
    Close(F);
  end;
end;

end.
