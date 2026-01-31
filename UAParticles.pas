unit UAParticles;

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Classes, System.Math,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.ExtCtrls,
  Winapi.GDIPAPI, Winapi.GDIPOBJ, System.Generics.Collections, Vcl.ComCtrls;

type
  TParticle = record
    X, Y: Single;
    VX, VY: Single;
    Radius: Single;
    Mass: Single;
    Life, MaxLife: Single;
    Restitution: Single;
    Fixed: Boolean;
    R, G, B, A: Byte;
    ARGB: Cardinal;
  end;

  TForm1 = class(TForm)
    PaintBox1: TPaintBox;
    Timer1: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure Timer1Timer(Sender: TObject);
    procedure PaintBox1Paint(Sender: TObject);
    procedure FormResize(Sender: TObject);
  private
    FGdiPlusToken: ULONG_PTR;
    FParticles: TList<TParticle>;
    FBackBmp: TBitmap;
    FBackgroundBmp: TBitmap;
    FSpawnAccumulator: Single;
    FCellSize: Integer;
    FGridCols, FGridRows: Integer;
    FGrid: TArray<TList<Integer>>;
    FBrushCache: TDictionary<Cardinal, TGPSolidBrush>;
    FMaxParticles: Integer;
    FSpawnRatePerSec: Single;

    procedure SpawnParticle(AX, AY: Single);
    procedure SpawnInitialParticles(Count: Integer);
    procedure UpdateParticles(Delta: Single);
    procedure DrawParticlesToBitmap;
    procedure ResolveCollisionIndices(iIndex, jIndex: Integer);
    procedure EnsureBitmapSize;
    procedure BuildBackgroundGradient;
    procedure InitGrid;
    procedure ClearGrid;
    procedure AddParticleToGrid(Index: Integer);
    function ARGBFromComponents(A, R, G, B: Byte): Cardinal;
    function GetBrushForARGB(Key: Cardinal): TGPSolidBrush;
  end;

var
  Form1: TForm1;

implementation

{$R *.dfm}

{ ---------- Helpers ---------- }
function TForm1.ARGBFromComponents(A, R, G, B: Byte): Cardinal;
begin
  Result := (Cardinal(A) shl 24) or (Cardinal(R) shl 16) or (Cardinal(G) shl 8)
    or Cardinal(B);
end;

function TForm1.GetBrushForARGB(Key: Cardinal): TGPSolidBrush;
begin
  if not FBrushCache.TryGetValue(Key, Result) then
  begin
    Result := TGPSolidBrush.Create(MakeColor(Byte(Key shr 24), Byte(Key shr 16),
      Byte(Key shr 8), Byte(Key)));
    FBrushCache.Add(Key, Result);
  end;
end;

{ ---------- Init / Cleanup GDI+ ---------- }
procedure TForm1.FormCreate(Sender: TObject);
var
  StartupInput: TGdiplusStartupInput;
begin
  Randomize;
  // GDI+ init
  StartupInput.GdiplusVersion := 1;
  StartupInput.DebugEventCallback := nil;
  StartupInput.SuppressBackgroundThread := False;
  StartupInput.SuppressExternalCodecs := False;
  FGdiPlusToken := 0;
  if GdiplusStartup(FGdiPlusToken, @StartupInput, nil) <> Ok then
    raise Exception.Create('GDI+ initialization failed');

  FParticles := TList<TParticle>.Create;
  FBackBmp := TBitmap.Create;
  FBackBmp.PixelFormat := pf32bit;
  FBackgroundBmp := TBitmap.Create;
  FBackgroundBmp.PixelFormat := pf32bit;
  EnsureBitmapSize;

  FCellSize := 50;
  InitGrid;

  FBrushCache := TDictionary<Cardinal, TGPSolidBrush>.Create;

  FMaxParticles := 1200; // cap global
  FSpawnRatePerSec := 120; // spawn réduit
  Timer1.Interval := 20; // ~50 FPS
  Timer1.Enabled := True;

  FSpawnAccumulator := 0;
  BuildBackgroundGradient;
  SpawnInitialParticles(100);
end;

procedure TForm1.FormDestroy(Sender: TObject);
var
  kv: TPair<Cardinal, TGPSolidBrush>;
  I: Integer;
begin
  Timer1.Enabled := False;

  for kv in FBrushCache do
    kv.Value.Free;
  FBrushCache.Free;

  for I := 0 to Length(FGrid) - 1 do
    FGrid[I].Free;

  FBackgroundBmp.Free;
  FBackBmp.Free;
  FParticles.Free;

  if FGdiPlusToken <> 0 then
    GdiplusShutdown(FGdiPlusToken);
end;

procedure TForm1.FormResize(Sender: TObject);
begin
  EnsureBitmapSize;
  BuildBackgroundGradient;
  InitGrid;
end;

procedure TForm1.EnsureBitmapSize;
begin
  if (PaintBox1.Width > 0) and (PaintBox1.Height > 0) then
  begin
    if (FBackBmp.Width <> PaintBox1.Width) or
      (FBackBmp.Height <> PaintBox1.Height) then
      FBackBmp.SetSize(PaintBox1.Width, PaintBox1.Height);
    if (FBackgroundBmp.Width <> PaintBox1.Width) or
      (FBackgroundBmp.Height <> PaintBox1.Height) then
      FBackgroundBmp.SetSize(PaintBox1.Width, PaintBox1.Height);
  end;
end;

{ ---------- Background gradient ---------- }
procedure TForm1.BuildBackgroundGradient;
var
  BmpCanvas: TCanvas;
  Y, H, Step: Integer;
  T: Single;
  StartR, StartG, StartB: Integer;
  EndR, EndG, EndB: Integer;
  Cr, Cg, Cb: Byte;
begin
  if (FBackgroundBmp.Width = 0) or (FBackgroundBmp.Height = 0) then
    Exit;

  StartR := 7;
  StartG := 26;
  StartB := 58;
  EndR := 5;
  EndG := 6;
  EndB := 18;

  BmpCanvas := FBackgroundBmp.Canvas;
  H := FBackgroundBmp.Height;
  Step := 2;

  Y := 0;
  while Y < H do
  begin
    T := Y / Max(1, H - 1);
    Cr := Byte(Round(StartR + (EndR - StartR) * T));
    Cg := Byte(Round(StartG + (EndG - StartG) * T));
    Cb := Byte(Round(StartB + (EndB - StartB) * T));
    BmpCanvas.Brush.Color := RGB(Cr, Cg, Cb);
    BmpCanvas.FillRect(Rect(0, Y, FBackgroundBmp.Width, Min(H, Y + Step)));
    Inc(Y, Step);
  end;
end;

{ ---------- Grid spatial ---------- }
procedure TForm1.InitGrid;
var
  Cols, Rows, I: Integer;
begin
  if (PaintBox1.Width = 0) or (PaintBox1.Height = 0) then
    Exit;
  Cols := Ceil(PaintBox1.Width / FCellSize);
  Rows := Ceil(PaintBox1.Height / FCellSize);
  FGridCols := Max(1, Cols);
  FGridRows := Max(1, Rows);

  for I := 0 to Length(FGrid) - 1 do
    FGrid[I].Free;

  SetLength(FGrid, FGridCols * FGridRows);
  for I := 0 to Length(FGrid) - 1 do
    FGrid[I] := TList<Integer>.Create;
end;

procedure TForm1.ClearGrid;
var
  I: Integer;
begin
  for I := 0 to Length(FGrid) - 1 do
    FGrid[I].Clear;
end;

procedure TForm1.AddParticleToGrid(Index: Integer);
var
  P: TParticle;
  Cx, Cy, Idx: Integer;
begin
  P := FParticles[Index];
  Cx := Trunc(P.X) div FCellSize;
  Cy := Trunc(P.Y) div FCellSize;
  if (Cx < 0) or (Cy < 0) or (Cx >= FGridCols) or (Cy >= FGridRows) then
    Exit;
  Idx := Cx + Cy * FGridCols;
  FGrid[Idx].Add(Index);
end;

{ ---------- Spawn ---------- }
procedure TForm1.SpawnParticle(AX, AY: Single);
var
  P: TParticle;
  Speed: Single;
  Angle: Single;
  C: Byte;
begin
  if FParticles.Count >= FMaxParticles then
    Exit;

  Angle := Random * 2 * Pi;
  Speed := 20 + Random * 160;
  P.X := AX;
  P.Y := AY;
  P.VX := Cos(Angle) * Speed;
  P.VY := Sin(Angle) * Speed;
  P.Radius := 2 + Random * 6;
  P.Mass := P.Radius * P.Radius * 0.5 + 0.1;
  P.MaxLife := 1.5 + Random * 2.5;
  P.Life := P.MaxLife;
  P.Restitution := 0.5 + Random * 0.5;
  P.Fixed := False;
  C := 150 + Random(106);
  P.A := 255;
  P.R := Round(255 * (P.Life / P.MaxLife));
  P.G := C;
  P.B := 200;
  P.ARGB := ARGBFromComponents(P.A, P.R, P.G, P.B);
  FParticles.Add(P);
end;

procedure TForm1.SpawnInitialParticles(Count: Integer);
var
  I: Integer;
  Rx, Ry: Single;
begin
  if Count <= 0 then
    Exit;
  if Count > FMaxParticles then
    Count := FMaxParticles;

  for I := 1 to Count do
  begin
    Rx := Random * Max(1, PaintBox1.Width - 1);
    Ry := Random * Max(1, PaintBox1.Height - 1);
    SpawnParticle(Rx, Ry);
  end;

  ClearGrid;
  for I := 0 to FParticles.Count - 1 do
    AddParticleToGrid(I);
end;

{ ---------- Physics (collisions) ---------- }
procedure TForm1.ResolveCollisionIndices(iIndex, jIndex: Integer);
var
  A, B: TParticle;
  Dx, Dy, Dist, Nx, Ny, Overlap, RelVel, SepVel, JImpulse, TotalMass: Single;
begin
  A := FParticles[iIndex];
  B := FParticles[jIndex];

  Dx := B.X - A.X;
  Dy := B.Y - A.Y;
  Dist := Sqrt(Dx * Dx + Dy * Dy);
  if Dist = 0 then
  begin
    Dx := 0.01;
    Dist := 0.01;
  end;

  if Dist < (A.Radius + B.Radius) then
  begin
    Nx := Dx / Dist;
    Ny := Dy / Dist;
    Overlap := (A.Radius + B.Radius) - Dist;
    TotalMass := A.Mass + B.Mass;

    if not A.Fixed then
    begin
      A.X := A.X - Nx * (Overlap * (B.Mass / TotalMass));
      A.Y := A.Y - Ny * (Overlap * (B.Mass / TotalMass));
    end;
    if not B.Fixed then
    begin
      B.X := B.X + Nx * (Overlap * (A.Mass / TotalMass));
      B.Y := B.Y + Ny * (Overlap * (A.Mass / TotalMass));
    end;

    RelVel := (B.VX - A.VX) * Nx + (B.VY - A.VY) * Ny;
    if RelVel <= 0 then
    begin
      SepVel := -(1 + Min(A.Restitution, B.Restitution)) * RelVel;
      JImpulse := SepVel / ((1 / A.Mass) + (1 / B.Mass));
      if not A.Fixed then
      begin
        A.VX := A.VX - (JImpulse / A.Mass) * Nx;
        A.VY := A.VY - (JImpulse / A.Mass) * Ny;
      end;
      if not B.Fixed then
      begin
        B.VX := B.VX + (JImpulse / B.Mass) * Nx;
        B.VY := B.VY + (JImpulse / B.Mass) * Ny;
      end;
    end;
  end;

  FParticles[iIndex] := A;
  FParticles[jIndex] := B;
end;

procedure TForm1.UpdateParticles(Delta: Single);
var
  I, j, Cx, Cy, Idx, Ni, Nj: Integer;
  P: TParticle;
  NeighborIdx: Integer;
  ListIdx: TList<Integer>;
  Nx, Ny: Integer;
begin
  for I := 0 to FParticles.Count - 1 do
  begin
    P := FParticles[I];

    if not P.Fixed then
    begin
      P.VX := P.VX * (1 - 0.25 * Delta);
      P.VY := P.VY * (1 - 0.25 * Delta);
      P.X := P.X + P.VX * Delta;
      P.Y := P.Y + P.VY * Delta;
    end;

    P.Life := P.Life - Delta;
    FParticles[I] := P;
  end;

  ClearGrid;
  for I := 0 to FParticles.Count - 1 do
    AddParticleToGrid(I);

  for Cx := 0 to FGridCols - 1 do
    for Cy := 0 to FGridRows - 1 do
    begin
      Idx := Cx + Cy * FGridCols;
      ListIdx := FGrid[Idx];
      for Ni := 0 to ListIdx.Count - 1 do
      begin
        I := ListIdx[Ni];
        for Nx := -1 to 1 do
          for Ny := -1 to 1 do
          begin
            if (Cx + Nx < 0) or (Cx + Nx >= FGridCols) or (Cy + Ny < 0) or
              (Cy + Ny >= FGridRows) then
              Continue;

            NeighborIdx := (Cx + Nx) + (Cy + Ny) * FGridCols;
            for Nj := 0 to FGrid[NeighborIdx].Count - 1 do
            begin
              j := FGrid[NeighborIdx][Nj];
              if j <= I then
                Continue;
              ResolveCollisionIndices(I, j);
            end;
          end;
      end;
    end;

  for I := FParticles.Count - 1 downto 0 do
  begin
    if (FParticles[I].Life <= 0) or (FParticles[I].X < -100) or
      (FParticles[I].X > PaintBox1.Width + 100) or (FParticles[I].Y < -100) or
      (FParticles[I].Y > PaintBox1.Height + 100) then
      FParticles.Delete(I);
  end;

  if FParticles.Count > FMaxParticles then
    for I := FParticles.Count - 1 downto FMaxParticles do
      FParticles.Delete(I);
end;

{ ---------- Drawing ---------- }
procedure TForm1.DrawParticlesToBitmap;
var
  G: TGPGraphics;
  Brush: TGPSolidBrush;
  BmpHandle: HDC;
  I: Integer;
  GPRect: TGPRectF;
  LifeRatio: Single;
  Key: Cardinal;
  B: TGPSolidBrush;
begin
  FBackBmp.Canvas.Draw(0, 0, FBackgroundBmp);

  BmpHandle := FBackBmp.Canvas.Handle;
  G := TGPGraphics.Create(BmpHandle);
  try
    G.SetSmoothingMode(SmoothingModeHighQuality);
    G.SetCompositingQuality(CompositingQualityHighSpeed);
    G.SetInterpolationMode(InterpolationModeHighQualityBicubic);
    G.SetCompositingMode(CompositingModeSourceOver);

    for I := 0 to FParticles.Count - 1 do
    begin
      LifeRatio := Max(0, FParticles[I].Life / FParticles[I].MaxLife);
      if LifeRatio <= 0 then
        Continue;

      Key := FParticles[I].ARGB;
      B := GetBrushForARGB(Key);
      if Abs(LifeRatio - 1.0) > 0.001 then
      begin
        Brush := TGPSolidBrush.Create
          (MakeColor(Round(Byte(Key shr 24) * LifeRatio), Byte(Key shr 16),
          Byte(Key shr 8), Byte(Key)));
        try
          GPRect.X := FParticles[I].X - FParticles[I].Radius;
          GPRect.Y := FParticles[I].Y - FParticles[I].Radius;
          GPRect.Width := FParticles[I].Radius * 2.0;
          GPRect.Height := FParticles[I].Radius * 2.0;
          G.FillEllipse(Brush, GPRect);
        finally
          Brush.Free;
        end;
      end
      else
      begin
        GPRect.X := FParticles[I].X - FParticles[I].Radius;
        GPRect.Y := FParticles[I].Y - FParticles[I].Radius;
        GPRect.Width := FParticles[I].Radius * 2.0;
        GPRect.Height := FParticles[I].Radius * 2.0;
        G.FillEllipse(B, GPRect);
      end;
    end;

  finally
    G.Free;
  end;
end;

{ ---------- Timer / Paint ---------- }

procedure TForm1.Timer1Timer(Sender: TObject);
var
  Dt: Single;
  ToSpawn: Integer;
  I: Integer;
  Rx, Ry: Single;
begin
  Dt := Timer1.Interval / 1000;
  FSpawnAccumulator := FSpawnAccumulator + FSpawnRatePerSec * Dt;
  ToSpawn := Trunc(FSpawnAccumulator);
  if ToSpawn > 0 then
  begin
    FSpawnAccumulator := FSpawnAccumulator - ToSpawn;
    for I := 1 to ToSpawn do
    begin
      Rx := Random * Max(1, PaintBox1.Width - 1);
      Ry := Random * Max(1, PaintBox1.Height - 1);
      SpawnParticle(Rx, Ry);
    end;
  end;

  UpdateParticles(Dt);
  DrawParticlesToBitmap;
  PaintBox1.Invalidate;
end;

procedure TForm1.PaintBox1Paint(Sender: TObject);
begin
  if Assigned(FBackBmp) then
    PaintBox1.Canvas.Draw(0, 0, FBackBmp);
end;

end.
