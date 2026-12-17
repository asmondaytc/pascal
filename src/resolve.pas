unit Resolve;

{$mode objfpc}{$H+}

{ Skill checks in the shape of the GURS probability engine.

  One check turns an effectiveness and a difficulty into a probability, draws
  a roll, and grades where that roll sat inside the success or failure band.
  The degree is that place in the band. Margin is effectiveness minus
  difficulty after factors, and it does not pick the degree.

  Tone Normal and the logistic model, at reference 10, give the published
  ladder. Matched skills are 50%. One step ahead, 1.5 points, is about 65%.
  Steepness and bias are stored in steps and converted with the reference
  step, so raising the reference does not steepen the curve.

  A player factor moves effectiveness. A world factor moves difficulty.
  A word is a number of steps. A raw value is applied as given: positive on
  the player side helps, positive on the world side makes the task harder.
  The world step follows this check's difficulty, before factors. The player
  step follows the reference.

  RollSkill and RollOpposed draw a roll in [0, 1). ResolveSkillAt and
  ResolveOpposedAt take the roll, so a test can pin it. A roll below 0 is
  clamped; it is not a request to draw. }

interface

const
  MAX_FACTORS = 8;

type
  TTone = (tnGrimdark, tnTough, tnNormal, tnHeroic, tnCinematic);
  TModel = (moLogistic, moLinear);
  TDegree = (
    dgCriticalSuccess, dgSolidSuccess, dgSuccess, dgNarrowSuccess,
    dgNarrowFailure, dgFailure, dgSolidFailure, dgCriticalFailure,
    dgHardFailure
  );
  TSide = (fsPlayer, fsWorld);

  TFactor = record
    Caption: string;
    Term: string;
    Side: TSide;
    Penalty: Boolean;
    UseValue: Boolean;
    Value: Double;
  end;

  TFactors = record
    Count: Integer;
    Items: array[0..MAX_FACTORS - 1] of TFactor;
  end;

  TResult = record
    Success: Boolean;
    HardFailure: Boolean;
    Probability: Double;
    Margin: Double;
    Roll: Double;
    Degree: TDegree;
    Effectiveness: Double;
    Difficulty: Double;
    Note: string;
  end;

var
  ReferenceValue: Double;
  Tone: TTone;
  Model: TModel;

procedure SetReference(Value: Double);
procedure SetTone(ATone: TTone);
procedure SetModel(AModel: TModel);

function StepSize(Anchor: Double): Double;
function DifficultyValue(const Term: string): Double;
function TermDelta(const Term: string; Penalty: Boolean; Side: TSide;
  WorldAnchor: Double; ScaleToTask: Boolean): Double;
function Chance(Effectiveness, Difficulty: Double): Double;
function DegreeFromRoll(Roll, Probability: Double; Success: Boolean): TDegree;
function DegreeLabel(Degree: TDegree): string;

procedure ClearFactors(var Factors: TFactors);
function NoFactors: TFactors;
function AddValueFactor(var Factors: TFactors; Side: TSide; Value: Double;
  const ALabel: string): Boolean;
function AddTermFactor(var Factors: TFactors; const Term: string; Side: TSide;
  Penalty: Boolean; const ALabel: string): Boolean;

function ResolveSkillAt(Effectiveness, Difficulty: Double; const Factors: TFactors;
  Roll: Double): TResult;
function RollSkill(Effectiveness, Difficulty: Double; const Factors: TFactors): TResult;
function ResolveOpposedAt(ActorSkill, OpponentSkill: Double; const Factors: TFactors;
  Circumstance, Roll: Double): TResult;
function RollOpposed(ActorSkill, OpponentSkill: Double; const Factors: TFactors;
  Circumstance: Double): TResult;

implementation

uses
  SysUtils;

type
  TToneParams = record
    OffsetMult: Double;
    K: Double;
    MidBias: Double;
    PlayerMult: Double;
    WorldMult: Double;
  end;

const
  { k and MidBias are per step. OffsetMult widens a difficulty term.
    PlayerMult and WorldMult scale word-sized factors on that side. }
  TONE_PARAMS: array[TTone] of TToneParams = (
    (OffsetMult: 1.35; K: 0.8375; MidBias: -0.7391; PlayerMult: 0.80; WorldMult: 1.25),
    (OffsetMult: 1.15; K: 0.7283; MidBias: -0.4432; PlayerMult: 0.90; WorldMult: 1.10),
    (OffsetMult: 1.00; K: 0.6190; MidBias:  0.0;    PlayerMult: 1.00; WorldMult: 1.00),
    (OffsetMult: 0.85; K: 0.5098; MidBias:  0.6331; PlayerMult: 1.10; WorldMult: 0.90),
    (OffsetMult: 0.70; K: 0.4006; MidBias:  1.5455; PlayerMult: 1.25; WorldMult: 0.80)
  );

function ClampRange(Value, Lo, Hi: Double): Double;
begin
  if Value < Lo then
    Result := Lo
  else if Value > Hi then
    Result := Hi
  else
    Result := Value;
end;

function DifficultyOffset(const Term: string; out Offset: Double): Boolean;
begin
  Offset := 0;
  Result := True;
  if CompareText(Term, 'trivial') = 0 then
    Offset := -4
  else if CompareText(Term, 'very_easy') = 0 then
    Offset := -3
  else if CompareText(Term, 'easy') = 0 then
    Offset := -2
  else if CompareText(Term, 'standard') = 0 then
    Offset := 0
  else if CompareText(Term, 'hard') = 0 then
    Offset := 2
  else if CompareText(Term, 'very_hard') = 0 then
    Offset := 3.5
  else if CompareText(Term, 'extreme') = 0 then
    Offset := 5
  else if CompareText(Term, 'near_impossible') = 0 then
    Offset := 7
  else
    Result := False;
end;

function FactorMagnitude(const Term: string; out Magnitude: Double): Boolean;
begin
  Magnitude := 0;
  Result := True;
  if CompareText(Term, 'tiny') = 0 then
    Magnitude := 0.5
  else if CompareText(Term, 'small') = 0 then
    Magnitude := 1
  else if CompareText(Term, 'moderate') = 0 then
    Magnitude := 1.5
  else if CompareText(Term, 'large') = 0 then
    Magnitude := 2.5
  else if CompareText(Term, 'huge') = 0 then
    Magnitude := 4
  else if CompareText(Term, 'massive') = 0 then
    Magnitude := 6
  else
    Result := False;
end;

procedure SetReference(Value: Double);
begin
  ReferenceValue := Value;
end;

procedure SetTone(ATone: TTone);
begin
  Tone := ATone;
end;

procedure SetModel(AModel: TModel);
begin
  Model := AModel;
end;

function StepSize(Anchor: Double): Double;
begin
  Result := Anchor * 0.15;
  if Result < 1 then
    Result := 1;
end;

function DifficultyValue(const Term: string): Double;
var
  Offset: Double;
begin
  if not DifficultyOffset(Term, Offset) then
    Offset := 0;
  Result := ReferenceValue + Offset * StepSize(ReferenceValue) * TONE_PARAMS[Tone].OffsetMult;
end;

function TermDelta(const Term: string; Penalty: Boolean; Side: TSide;
  WorldAnchor: Double; ScaleToTask: Boolean): Double;
var
  Steps, Anchor, Mult, Magnitude: Double;
begin
  if not FactorMagnitude(Term, Steps) then
    Exit(0);
  Anchor := ReferenceValue;
  Mult := TONE_PARAMS[Tone].PlayerMult;
  if Side = fsWorld then
  begin
    if ScaleToTask then
      Anchor := WorldAnchor;
    Mult := TONE_PARAMS[Tone].WorldMult;
  end;
  Magnitude := Steps * StepSize(Anchor) * Mult;
  if Side = fsWorld then
  begin
    if Penalty then
      Result := Magnitude
    else
      Result := -Magnitude;
  end
  else if Penalty then
    Result := -Magnitude
  else
    Result := Magnitude;
end;

function CurveK: Double;
begin
  Result := TONE_PARAMS[Tone].K / StepSize(ReferenceValue);
end;

function CurveBias: Double;
begin
  Result := TONE_PARAMS[Tone].MidBias * StepSize(ReferenceValue);
end;

function Chance(Effectiveness, Difficulty: Double): Double;
var
  Score, K, Slope: Double;
begin
  K := CurveK;
  Score := Effectiveness - Difficulty + CurveBias;
  if Model = moLinear then
  begin
    { Same 90% point as the logistic with this k. A matched score is 0.5. }
    Slope := 0.4 * K / Ln(9);
    Result := ClampRange(0.5 + Score * Slope, 0.001, 0.999);
  end
  else
  begin
    Score := ClampRange(Score, -50, 50);
    Result := 1 / (1 + Exp(-K * Score));
    Result := ClampRange(Result, 0.001, 0.999);
  end;
end;

function DegreeFromRoll(Roll, Probability: Double; Success: Boolean): TDegree;
var
  Span, Quality: Double;
begin
  if Success then
  begin
    Span := Probability;
    if Span < 0.001 then
      Span := 0.001;
    Quality := 1 - (Roll / Span);
    if Quality >= 0.85 then
      Result := dgCriticalSuccess
    else if Quality >= 0.55 then
      Result := dgSolidSuccess
    else if Quality >= 0.25 then
      Result := dgSuccess
    else
      Result := dgNarrowSuccess;
  end
  else
  begin
    Span := 1 - Probability;
    if Span < 0.001 then
      Span := 0.001;
    Quality := (Roll - Probability) / Span;
    if Quality >= 0.85 then
      Result := dgCriticalFailure
    else if Quality >= 0.55 then
      Result := dgSolidFailure
    else if Quality >= 0.25 then
      Result := dgFailure
    else
      Result := dgNarrowFailure;
  end;
end;

function DegreeLabel(Degree: TDegree): string;
begin
  case Degree of
    dgCriticalSuccess: Result := 'CriticalSuccess';
    dgSolidSuccess: Result := 'SolidSuccess';
    dgSuccess: Result := 'Success';
    dgNarrowSuccess: Result := 'NarrowSuccess';
    dgNarrowFailure: Result := 'NarrowFailure';
    dgFailure: Result := 'Failure';
    dgSolidFailure: Result := 'SolidFailure';
    dgCriticalFailure: Result := 'CriticalFailure';
    dgHardFailure: Result := 'HardFailure';
  else
    Result := '';
  end;
end;

procedure ClearFactors(var Factors: TFactors);
begin
  Factors.Count := 0;
end;

function NoFactors: TFactors;
begin
  Result.Count := 0;
end;

function AddFactor(var Factors: TFactors; const Term, ALabel: string; Side: TSide;
  Penalty, UseValue: Boolean; Value: Double): Boolean;
begin
  if (Factors.Count < 0) or (Factors.Count >= MAX_FACTORS) then
    Exit(False);
  Factors.Items[Factors.Count].Caption := ALabel;
  Factors.Items[Factors.Count].Term := Term;
  Factors.Items[Factors.Count].Side := Side;
  Factors.Items[Factors.Count].Penalty := Penalty;
  Factors.Items[Factors.Count].UseValue := UseValue;
  Factors.Items[Factors.Count].Value := Value;
  Inc(Factors.Count);
  Result := True;
end;

function AddValueFactor(var Factors: TFactors; Side: TSide; Value: Double;
  const ALabel: string): Boolean;
begin
  Result := AddFactor(Factors, '', ALabel, Side, False, True, Value);
end;

function AddTermFactor(var Factors: TFactors; const Term: string; Side: TSide;
  Penalty: Boolean; const ALabel: string): Boolean;
begin
  Result := AddFactor(Factors, Term, ALabel, Side, Penalty, False, 0);
end;

function ResolveCore(Effectiveness, BaseDifficulty, Roll: Double;
  const Factors: TFactors): TResult;
var
  I, N: Integer;
  Delta, Steps: Double;
  Item: TFactor;
begin
  Result.Success := False;
  Result.HardFailure := False;
  Result.Note := '';
  Result.Effectiveness := Effectiveness;
  Result.Difficulty := BaseDifficulty;
  N := Factors.Count;
  if (N < 0) or (N > MAX_FACTORS) then
    N := 0;
  for I := 0 to N - 1 do
  begin
    Item := Factors.Items[I];
    if Item.UseValue then
      Delta := Item.Value
    else if not FactorMagnitude(Item.Term, Steps) then
    begin
      Delta := 0;
      if Result.Note <> '' then
        Result.Note := Result.Note + '; ';
      Result.Note := Result.Note + 'unknown factor ' + Item.Term;
    end
    else
      Delta := TermDelta(Item.Term, Item.Penalty, Item.Side, BaseDifficulty, True);
    if Item.Side = fsWorld then
      Result.Difficulty := Result.Difficulty + Delta
    else
      Result.Effectiveness := Result.Effectiveness + Delta;
  end;
  Result.Margin := Result.Effectiveness - Result.Difficulty;
  Result.Probability := Chance(Result.Effectiveness, Result.Difficulty);
  Result.Roll := ClampRange(Roll, 0, 1);
  Result.Success := Result.Roll <= Result.Probability;
  Result.Degree := DegreeFromRoll(Result.Roll, Result.Probability, Result.Success);
end;

function ResolveSkillAt(Effectiveness, Difficulty: Double; const Factors: TFactors;
  Roll: Double): TResult;
begin
  Result := ResolveCore(Effectiveness, Difficulty, Roll, Factors);
end;

function RollSkill(Effectiveness, Difficulty: Double; const Factors: TFactors): TResult;
begin
  Result := ResolveSkillAt(Effectiveness, Difficulty, Factors, Random);
end;

function ResolveOpposedAt(ActorSkill, OpponentSkill: Double; const Factors: TFactors;
  Circumstance, Roll: Double): TResult;
begin
  { Circumstance is points added to the opponent. A difficulty word contributes
    DifficultyValue(word) - ReferenceValue, the offset, not the whole number. }
  Result := ResolveCore(ActorSkill, OpponentSkill + Circumstance, Roll, Factors);
end;

function RollOpposed(ActorSkill, OpponentSkill: Double; const Factors: TFactors;
  Circumstance: Double): TResult;
begin
  Result := ResolveOpposedAt(ActorSkill, OpponentSkill, Factors, Circumstance, Random);
end;

initialization
  ReferenceValue := 10;
  Tone := tnNormal;
  Model := moLogistic;
end.
