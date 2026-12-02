unit main_form;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Forms, Controls, Graphics, Dialogs, StdCtrls,
  ExtCtrls, ComCtrls, Grids, Clipbrd, dns_core, ip_geo;

type
  TMainForm = class(TForm)
  private
    FInput, FDetails: TMemo;
    FGrid: TStringGrid;
    FType, FServer: TComboBox;
    FBypass, FGeoEnabled: TCheckBox;
    FExtract, FStart, FStop, FPaste, FClear, FCopy, FExport: TButton;
    FStatus, FInputStatus: TLabel;
    FProgress: TProgressBar;
    FTimer: TTimer;
    FBatch: TDnsBatch;
    FGeoLookup: TGeoLookup;
    FJobs: TJobs;
    FRejected: TStringList;
    FClosing, FCancelled: Boolean;
    FStartedAt: QWord;
    procedure MakeUI;
    procedure ExtractClick(Sender: TObject);
    procedure StartClick(Sender: TObject);
    procedure StopClick(Sender: TObject);
    procedure PasteClick(Sender: TObject);
    procedure ClearClick(Sender: TObject);
    procedure CopyClick(Sender: TObject);
    procedure ExportClick(Sender: TObject);
    procedure TimerTick(Sender: TObject);
    procedure GridSelect(Sender: TObject; ACol, ARow: Integer; var CanSelect: Boolean);
    procedure GridDraw(Sender: TObject; ACol, ARow: Integer; Rect: TRect;
      State: TGridDrawState);
    procedure CheckClose(Sender: TObject; var CanClose: Boolean);
    procedure FormKeys(Sender: TObject; var Key: Word; Shift: TShiftState);
    procedure InputChanged(Sender: TObject);
    function Prepare: Boolean;
    function ServerAddress: string;
    procedure SetBusy(Busy: Boolean);
    procedure RefreshGrid;
    procedure ShowDetails;
  public
    constructor Create(AOwner: TComponent); override;
    destructor Destroy; override;
  end;

var MainForm: TMainForm;

implementation

uses Windows;

constructor TMainForm.Create(AOwner: TComponent);
begin
  inherited CreateNew(AOwner);
  Caption := '批量域名 DNS 查询';
  Font.Name := 'Microsoft YaHei UI';
  Font.Size := 10;
  Color := $F8F9FB;
  Position := poScreenCenter;
  ClientWidth := 1320;
  ClientHeight := 780;
  Constraints.MinWidth := 1000;
  Constraints.MinHeight := 700;
  KeyPreview := True;
  OnKeyDown := @FormKeys;
  OnCloseQuery := @CheckClose;
  FRejected := TStringList.Create;
  FGeoLookup := TGeoLookup.Create;
  MakeUI;
end;

destructor TMainForm.Destroy;
begin
  FTimer.Enabled := False;
  FBatch.Free;
  FGeoLookup.Free;
  FRejected.Free;
  inherited Destroy;
end;

procedure TMainForm.MakeUI;
var Header, InputPane, InputBar, Options, OutputBar, Bottom: TPanel;
  L: TLabel; Split: TSplitter;

  function Panel(AParent: TWinControl; AAlign: TAlign; AHeight: Integer): TPanel;
  begin
    Result := TPanel.Create(Self);
    Result.Parent := AParent;
    Result.BevelOuter := bvNone;
    Result.Align := AAlign;
    Result.Height := AHeight;
    Result.ParentColor := True;
  end;

  function LabelAt(AParent: TWinControl; const Text: string;
    X, Y: Integer): TLabel;
  begin
    Result := TLabel.Create(Self);
    Result.Parent := AParent;
    Result.Caption := Text;
    Result.SetBounds(X, Y, 0, 0);
    Result.Font.Color := $505560;
  end;

  function ButtonAt(AParent: TWinControl; const Text: string;
    X, Y, W: Integer; Handler: TNotifyEvent): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent := AParent;
    Result.Caption := Text;
    Result.SetBounds(X, Y, W, 32);
    Result.OnClick := Handler;
  end;

begin
  BorderWidth := 16;
  Header := Panel(Self, alTop, 68);
  L := LabelAt(Header, '批量域名 DNS 查询', 0, 0);
  L.Font.Size := 20;
  L.Font.Style := [fsBold];
  L.Font.Color := $403321;
  LabelAt(Header, '粘贴网址或域名 → 自动提取、去重 → 批量解析', 1, 42);

  InputPane := Panel(Self, alTop, 218);
  InputPane.Top := 70;
  InputBar := Panel(InputPane, alTop, 42);
  LabelAt(InputBar, '输入列表', 0, 8).Font.Style := [fsBold];
  FPaste := ButtonAt(InputBar, '粘贴', 100, 1, 76, @PasteClick);
  FClear := ButtonAt(InputBar, '清空', 184, 1, 76, @ClearClick);
  FExtract := ButtonAt(InputBar, '仅提取域名', 268, 1, 120, @ExtractClick);
  FInputStatus := LabelAt(InputBar, '支持空行、逗号分隔，最多 5000 个域名', 408, 9);
  FInputStatus.ShowHint := True;
  FInput := TMemo.Create(Self);
  FInput.Parent := InputPane;
  FInput.Align := alClient;
  FInput.ScrollBars := ssBoth;
  FInput.WordWrap := False;
  FInput.Font.Name := 'Consolas';
  FInput.Font.Size := 11;
  FInput.Hint := '例如 https://www.example.com:443/path 或 example.com；每行一个或多个。';
  FInput.ShowHint := True;
  FInput.OnChange := @InputChanged;

  Options := Panel(Self, alTop, 58);
  Options.Top := 290;
  LabelAt(Options, '记录类型', 0, 20);
  FType := TComboBox.Create(Self);
  FType.Parent := Options;
  FType.SetBounds(76, 14, 110, 30);
  FType.Style := csDropDownList;
  FType.Items.CommaText := 'A,AAAA,CNAME,MX,NS,TXT,SOA';
  FType.ItemIndex := 0;
  LabelAt(Options, 'DNS 服务器', 206, 20);
  FServer := TComboBox.Create(Self);
  FServer.Parent := Options;
  FServer.SetBounds(308, 14, 185, 30);
  FServer.Items.Add('系统默认');
  FServer.Items.Add('1.1.1.1');
  FServer.Items.Add('8.8.8.8');
  FServer.Items.Add('223.5.5.5');
  FServer.ItemIndex := 0;
  FServer.Hint := '使用系统 DNS，或输入自定义 DNS 服务器 IPv4 地址。';
  FServer.ShowHint := True;
  FBypass := TCheckBox.Create(Self);
  FBypass.Parent := Options;
  FBypass.Caption := '跳过本机 DNS 缓存';
  FBypass.SetBounds(512, 17, 184, 26);
  FBypass.Checked := True;
  FStart := ButtonAt(Options, '开始解析', 718, 12, 120, @StartClick);
  FStart.Font.Style := [fsBold];
  FStart.Default := False;
  FStop := ButtonAt(Options, '停止', 850, 12, 90, @StopClick);
  FStop.Enabled := False;
  FStop.Hint := '停止分派新任务；已发出的查询等待 Windows 返回或超时。';
  FStop.ShowHint := True;

  OutputBar := Panel(Self, alTop, 70);
  OutputBar.Top := 350;
  LabelAt(OutputBar, '解析结果', 0, 12).Font.Style := [fsBold];
  FCopy := ButtonAt(OutputBar, '复制全部结果', 100, 5, 136, @CopyClick);
  FCopy.Enabled := False;
  FExport := ButtonAt(OutputBar, '导出 CSV', 246, 5, 116, @ExportClick);
  FExport.Enabled := False;
  FGeoEnabled := TCheckBox.Create(Self);
  FGeoEnabled.Parent := OutputBar;
  FGeoEnabled.Caption := '查询 IP 地理位置';
  FGeoEnabled.SetBounds(382, 10, 172, 26);
  FGeoEnabled.Checked := True;
  FGeoEnabled.Hint := '通过 HTTPS 向 ipwho.is 提交解析出的 IP；相同 IP 的位置复用 24 小时（本次运行期间）。';
  FGeoEnabled.ShowHint := True;
  LabelAt(OutputBar, '选中一行查看完整记录 · Ctrl+Enter 开始', 572, 13);
  LabelAt(OutputBar, '位置来自 ipwho.is（联网），仅供参考；CDN 地址可能显示边缘节点位置。', 0, 46);

  Bottom := Panel(Self, alBottom, 48);
  FStatus := LabelAt(Bottom, '就绪。粘贴域名后点击“开始解析”。', 0, 9);
  FProgress := TProgressBar.Create(Self);
  FProgress.Parent := Bottom;
  FProgress.Align := alBottom;
  FProgress.Height := 8;
  FProgress.Min := 0;
  FProgress.Max := 100;

  FDetails := TMemo.Create(Self);
  FDetails.Parent := Self;
  FDetails.Align := alBottom;
  FDetails.Height := 100;
  FDetails.ReadOnly := True;
  FDetails.ScrollBars := ssBoth;
  FDetails.WordWrap := False;
  FDetails.Color := $F0F3F7;
  FDetails.Font.Name := 'Consolas';
  FDetails.Font.Size := 10;
  FDetails.Text := '完整记录显示在这里。TTL 单位为秒，耗时单位为毫秒。';
  Split := TSplitter.Create(Self);
  Split.Parent := Self;
  Split.Align := alBottom;
  Split.Height := 6;

  FGrid := TStringGrid.Create(Self);
  FGrid.Parent := Self;
  FGrid.Align := alClient;
  FGrid.ColCount := 8;
  FGrid.RowCount := 2;
  FGrid.FixedCols := 0;
  FGrid.FixedRows := 1;
  FGrid.DefaultRowHeight := 29;
  FGrid.Options := [goFixedVertLine, goFixedHorzLine, goVertLine, goHorzLine,
    goColSizing, goRowSelect, goThumbTracking];
  FGrid.Cells[0, 0] := '#';
  FGrid.Cells[1, 0] := '域名';
  FGrid.Cells[2, 0] := '状态';
  FGrid.Cells[3, 0] := '解析结果';
  FGrid.Cells[4, 0] := 'IP 地理位置';
  FGrid.Cells[5, 0] := 'TTL / 秒';
  FGrid.Cells[6, 0] := '耗时 / ms';
  FGrid.Cells[7, 0] := '类型';
  FGrid.ColWidths[0] := 42;
  FGrid.ColWidths[1] := 210;
  FGrid.ColWidths[2] := 150;
  FGrid.ColWidths[3] := 330;
  FGrid.ColWidths[4] := 390;
  FGrid.ColWidths[5] := 90;
  FGrid.ColWidths[6] := 85;
  FGrid.ColWidths[7] := 64;
  FGrid.OnSelectCell := @GridSelect;
  FGrid.OnDrawCell := @GridDraw;
  FTimer := TTimer.Create(Self);
  FTimer.Enabled := False;
  FTimer.Interval := 150;
  FTimer.OnTimer := @TimerTick;
  ActiveControl := FInput;
end;

procedure TMainForm.InputChanged(Sender: TObject);
begin
  FInputStatus.Caption := '输入已更新，点击提取或解析';
  FInputStatus.Hint := '';
end;

function TMainForm.Prepare: Boolean;
var Domains: TStringList; I, Duplicates: Integer;
begin
  Result := False;
  Domains := TStringList.Create;
  try
    try ExtractDomains(FInput.Text, Domains, FRejected, Duplicates);
    except on E: Exception do begin MessageDlg(E.Message, mtError, [mbOK], 0); Exit; end; end;
    FInputStatus.Caption := Format('%d 个域名 · 去重 %d · 忽略 %d',
      [Domains.Count, Duplicates, FRejected.Count]);
    FInputStatus.Hint := string('未识别的内容：') + LineEnding + FRejected.Text;
    if Domains.Count = 0 then begin
      MessageDlg('未识别到有效域名。请粘贴网址或域名，例如 example.com。', mtInformation, [mbOK], 0);
      Exit;
    end;
    SetLength(FJobs, 0);
    SetLength(FJobs, Domains.Count);
    for I := 0 to Domains.Count - 1 do begin
      FJobs[I].Result.Domain := Domains[I];
      FJobs[I].Result.Kind := FType.Text;
      FJobs[I].Result.Status := '等待查询';
    end;
    FProgress.Position := 0;
    FProgress.Max := Domains.Count;
    RefreshGrid;
    Result := True;
  finally Domains.Free; end;
end;

procedure TMainForm.ExtractClick(Sender: TObject);
var I: Integer; S: string;
begin
  if not Prepare then Exit;
  S := '';
  for I := 0 to High(FJobs) do S := S + FJobs[I].Result.Domain + LineEnding;
  FInput.OnChange := nil;
  FInput.Text := S;
  FInput.OnChange := @InputChanged;
  FStatus.Caption := Format('已提取 %d 个域名，可点击“开始解析”。', [Length(FJobs)]);
end;

function TMainForm.ServerAddress: string;
begin
  Result := Trim(FServer.Text);
  if Result = string('系统默认') then Result := '';
end;

procedure TMainForm.StartClick(Sender: TObject);
var Domains: TStringList; I: Integer; Address: DWORD; Server: string; Geo: TGeoLookup;
begin
  if FBatch <> nil then Exit;
  Server := ServerAddress;
  if (Server <> '') and not ParseIPv4(Server, Address) then begin
    MessageDlg('DNS 服务器请输入 IPv4 地址，例如 223.5.5.5；也可选择“系统默认”。',
      mtWarning, [mbOK], 0);
    Exit;
  end;
  if not Prepare then Exit;
  Domains := TStringList.Create;
  try
    for I := 0 to High(FJobs) do Domains.Add(FJobs[I].Result.Domain);
    FCancelled := False;
    FStartedAt := GetTickCount64;
    try
      Geo := nil;
      if FGeoEnabled.Checked then Geo := FGeoLookup;
      FBatch := TDnsBatch.Create(Domains, RecordTypes[FType.ItemIndex], Server, FBypass.Checked, 4, Geo);
      SetBusy(True);
      FStatus.Caption := '正在解析，4 个并发查询…';
      FTimer.Enabled := True;
    except on E: Exception do MessageDlg(E.Message, mtError, [mbOK], 0); end;
  finally Domains.Free; end;
end;

procedure TMainForm.SetBusy(Busy: Boolean);
begin
  FInput.ReadOnly := Busy;
  FExtract.Enabled := not Busy;
  FStart.Enabled := not Busy;
  FStop.Enabled := Busy;
  FPaste.Enabled := not Busy;
  FClear.Enabled := not Busy;
  FType.Enabled := not Busy;
  FServer.Enabled := not Busy;
  FBypass.Enabled := not Busy;
  FGeoEnabled.Enabled := not Busy;
end;

procedure TMainForm.StopClick(Sender: TObject);
begin
  if FBatch = nil then Exit;
  FCancelled := True;
  FBatch.Cancel;
  FStop.Enabled := False;
  FStatus.Caption := '正在停止：等待已发出的 DNS / 位置查询返回或超时…';
end;

procedure TMainForm.TimerTick(Sender: TObject);
var Done: Boolean; I, Finished, Success, Failed, Cancelled: Integer; Prefix: string;
begin
  if FBatch = nil then Exit;
  FJobs := FBatch.Snapshot(Done);
  Finished := 0; Success := 0; Failed := 0; Cancelled := 0;
  for I := 0 to High(FJobs) do
    if FJobs[I].State in [2, 3] then begin
      Inc(Finished);
      if FJobs[I].State = 3 then Inc(Cancelled)
      else if FJobs[I].Result.Success then Inc(Success) else Inc(Failed);
    end;
  FProgress.Position := Finished;
  RefreshGrid;
  if Done then begin
    FTimer.Enabled := False;
    FreeAndNil(FBatch);
    SetBusy(False);
    Prefix := '完成';
    if FCancelled then Prefix := '已停止';
  end else if FCancelled then Prefix := '正在停止，等待当前查询返回'
  else Prefix := '正在解析 / 查询位置';
  FStatus.Caption := Format('%s · %d/%d · 成功 %d · 无记录/失败 %d · 取消 %d · %.1f 秒',
    [Prefix, Finished, Length(FJobs), Success, Failed, Cancelled,
     (GetTickCount64 - FStartedAt) / 1000]);
  if Done and FClosing then Close;
end;

procedure TMainForm.RefreshGrid;
var I, Row: Integer;
  procedure Cell(Col, ARow: Integer; const Value: string);
  begin
    if FGrid.Cells[Col, ARow] <> Value then FGrid.Cells[Col, ARow] := Value;
  end;
begin
  FGrid.BeginUpdate;
  try
    if Length(FJobs) > 0 then FGrid.RowCount := Length(FJobs) + 1
    else begin FGrid.RowCount := 2; FGrid.Rows[1].Clear; end;
    for I := 0 to High(FJobs) do begin
      Row := I + 1;
      Cell(0, Row, IntToStr(Row));
      Cell(1, Row, FJobs[I].Result.Domain);
      Cell(2, Row, FJobs[I].Result.Status);
      Cell(3, Row, FJobs[I].Result.Answer);
      Cell(4, Row, FJobs[I].Result.Geography);
      Cell(5, Row, FJobs[I].Result.TTL);
      if FJobs[I].State in [2, 4, 5] then Cell(6, Row, IntToStr(FJobs[I].Result.Elapsed))
      else Cell(6, Row, '');
      Cell(7, Row, FJobs[I].Result.Kind);
    end;
  finally FGrid.EndUpdate; end;
  FCopy.Enabled := Length(FJobs) > 0;
  FExport.Enabled := FCopy.Enabled;
  ShowDetails;
end;

procedure TMainForm.ShowDetails;
var I: Integer; S: string;
begin
  I := FGrid.Row - 1;
  if (I < 0) or (I >= Length(FJobs)) then begin FDetails.Clear; Exit; end;
  S := FJobs[I].Result.Domain + '  [' + FJobs[I].Result.Kind + ']  ' +
    FJobs[I].Result.Status + LineEnding + QueryDetails(FJobs[I].Result);
  if Trim(FDetails.Text) <> Trim(S) then FDetails.Text := S;
end;

procedure TMainForm.GridSelect(Sender: TObject; ACol, ARow: Integer; var CanSelect: Boolean);
begin
  // OnSelectCell fires before Row changes; use the incoming row index.
  if (ARow > 0) and (ARow <= Length(FJobs)) then
    FDetails.Text := FJobs[ARow-1].Result.Domain + '  [' + FJobs[ARow-1].Result.Kind +
      ']  ' + FJobs[ARow-1].Result.Status + LineEnding + QueryDetails(FJobs[ARow-1].Result);
end;

procedure TMainForm.GridDraw(Sender: TObject; ACol, ARow: Integer; Rect: TRect;
  State: TGridDrawState);
var S: string;
begin
  if (ACol <> 2) or (ARow = 0) or (ARow > Length(FJobs)) then Exit;
  if not (gdSelected in State) then begin
    FGrid.Canvas.FillRect(Rect);
    if FJobs[ARow-1].Result.Success then FGrid.Canvas.Font.Color := $347A21
    else if FJobs[ARow-1].State = 2 then FGrid.Canvas.Font.Color := $3658B7
    else FGrid.Canvas.Font.Color := $706050;
    S := FGrid.Cells[ACol, ARow];
    FGrid.Canvas.TextRect(Rect, Rect.Left + 5, Rect.Top + 5, S);
  end;
end;

procedure TMainForm.PasteClick(Sender: TObject);
begin FInput.Text := Clipboard.AsText; end;

procedure TMainForm.ClearClick(Sender: TObject);
begin
  FInput.Clear;
  FRejected.Clear;
  SetLength(FJobs, 0);
  RefreshGrid;
  FProgress.Position := 0;
  FInputStatus.Caption := '支持空行、逗号分隔，最多 5000 个域名';
  FInputStatus.Hint := '';
  FStatus.Caption := '已清空。';
  FInput.SetFocus;
end;

procedure TMainForm.CopyClick(Sender: TObject);
begin
  Clipboard.AsText := ResultsText(FJobs, False);
  if FBatch = nil then FStatus.Caption := '已复制全部结果，可直接粘贴到 Excel。';
end;

procedure TMainForm.ExportClick(Sender: TObject);
var D: TSaveDialog;
begin
  D := TSaveDialog.Create(Self);
  try
    D.Title := '导出 DNS 查询结果';
    D.Filter := 'CSV 文件 (*.csv)|*.csv';
    D.DefaultExt := 'csv';
    D.FileName := 'dns_' + FormatDateTime('yyyymmdd_hhnnss', Now) + '.csv';
    D.Options := D.Options + [ofOverwritePrompt, ofPathMustExist];
    if D.Execute then try
      SaveUtf8(D.FileName, ResultsText(FJobs, True), True);
      if FBatch = nil then FStatus.Caption := string('已导出：') + D.FileName;
    except on E: Exception do MessageDlg(string('导出失败：') + E.Message, mtError, [mbOK], 0); end;
  finally D.Free; end;
end;

procedure TMainForm.CheckClose(Sender: TObject; var CanClose: Boolean);
begin
  CanClose := FBatch = nil;
  if not CanClose then begin
    FClosing := True;
    StopClick(nil);
    Caption := '批量域名 DNS 查询 · 正在等待当前查询结束后退出';
  end;
end;

procedure TMainForm.FormKeys(Sender: TObject; var Key: Word; Shift: TShiftState);
begin
  if (Key = VK_RETURN) and (Shift = [ssCtrl]) then begin
    if FStart.Enabled then StartClick(nil);
    Key := 0;
  end;
end;

end.
