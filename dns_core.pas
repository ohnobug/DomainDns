unit dns_core;

{$mode objfpc}{$H+}{$codepage utf8}
{$packrecords c}

interface

uses Classes, SysUtils, Windows, RegExpr, SyncObjs, ip_geo;

const
  MaxDomains = 5000;
  RecordTypes: array[0..6] of Word = (1, 28, 5, 15, 2, 16, 6);
  DnsNoHostsFile = $40;
  DnsBypassCache = $8;
  DnsWireOnly = $100;

type
  TQueryResult = record
    Domain, Kind, Status, Answer, TTL, Details, Addresses, Geography: string;
    ErrorCode: LongInt;
    Elapsed: QWord;
    Success: Boolean;
  end;
  TJob = record
    State: Integer; // 0 waiting, 1 DNS, 2 finished, 3 cancelled, 4 geo queued, 5 geo running
    Result: TQueryResult;
  end;
  TJobs = array of TJob;
  TDnsBatch = class;
  TDnsWorker = class(TThread)
  private
    FBatch: TDnsBatch;
  protected
    procedure Execute; override;
  public
    constructor Create(ABatch: TDnsBatch);
  end;
  TDnsGeoWorker = class(TThread)
  private
    FBatch: TDnsBatch;
  protected
    procedure Execute; override;
  public
    constructor Create(ABatch: TDnsBatch);
  end;
  TDnsBatch = class
  private
    FLock: TCriticalSection;
    FJobs: TJobs;
    FWorkers: array of TThread;
    FNext, FActive, FDnsActive: Integer;
    FCancel: Boolean;
    FType: Word;
    FServer: string;
    FBypass: Boolean;
    FGeoLookup: TGeoLookup; // Owned by caller, outlives batch; one location worker.
    function Take(out Index: Integer; out Domain: string): Boolean;
    function TakeGeo(out Index: Integer; out Value: TQueryResult): Boolean;
    function IsCancelled: Boolean;
    procedure StoreResult(Index: Integer; const Value: TQueryResult);
    procedure StoreGeography(Index: Integer; const Value: string);
    procedure WorkerDone(IsDns: Boolean);
  public
    constructor Create(Domains: TStrings; AType: Word; const Server: string;
      Bypass: Boolean; WorkerCount: Integer = 4; GeoLookup: TGeoLookup = nil);
    destructor Destroy; override;
    procedure Cancel;
    function Snapshot(out Done: Boolean): TJobs;
  end;

function NormalizeDomain(const Token: string): string;
procedure ExtractDomains(const Input: string; Domains, Rejected: TStrings;
  out Duplicates: Integer);
function ParseIPv4(const S: string; out Address: DWORD): Boolean;
function TypeName(AType: Word): string;
function QueryDns(const Domain: string; AType: Word; const Server: string;
  Bypass: Boolean): TQueryResult;
function CsvCell(const S: string): string;
function ResultsText(const Jobs: TJobs; CSV: Boolean): string;
function QueryDetails(const Value: TQueryResult): string;
procedure SaveUtf8(const FileName, Content: string; BOM: Boolean);

implementation

type
  PDnsRecord = ^TDnsRecord;
  TDnsRecord = record
    Next: PDnsRecord;
    Name: PWideChar;
    Kind, DataLength: Word;
    Flags, TTL, Reserved: DWORD;
    case Byte of
      0: (IPv4: DWORD);
      1: (Target: PWideChar);
      2: (IPv6: array[0..15] of Byte);
      3: (Exchange: PWideChar; Preference, Pad: Word);
      4: (TextCount: DWORD; TextFirst: PWideChar);
      5: (PrimaryServer, Administrator: PWideChar;
          Serial, Refresh, Retry, Expire, MinimumTTL: DWORD);
  end;
  TServerList = record
    Count, Address: DWORD;
  end;

function WinDnsQuery(Name: PWideChar; Kind: Word; Options: DWORD;
  Servers: Pointer; out Records: PDnsRecord; Reserved: Pointer): LongInt;
  stdcall; external 'dnsapi.dll' name 'DnsQuery_W';
procedure WinDnsFree(Records: PDnsRecord; FreeType: Integer);
  stdcall; external 'dnsapi.dll' name 'DnsRecordListFree';
function WinIdnToAscii(Flags: DWORD; Input: PWideChar; InputLength: Integer;
  Output: PWideChar; OutputLength: Integer): Integer;
  stdcall; external 'normaliz.dll' name 'IdnToAscii';

function NormalizeDomain(const Token: string): string;
var
  S, Port: string;
  I, P, N: Integer;
  U, A: UnicodeString;
  R: TRegExpr;
begin
  Result := '';
  S := Trim(Token);
  while (S <> '') and (S[1] in ['(', '[', '{', '"', '''']) do Delete(S, 1, 1);
  while (S <> '') and (S[Length(S)] in [')', ']', '}', '"', '''', ',', ';', '!']) do
    Delete(S, Length(S), 1);
  P := Pos('://', S);
  if P > 0 then begin
    R := TRegExpr.Create;
    try
      R.Expression := '^[a-zA-Z][a-zA-Z0-9+.-]*$';
      if not R.Exec(Copy(S, 1, P - 1)) then Exit;
    finally R.Free; end;
    Delete(S, 1, P + 2);
  end else if Copy(S, 1, 2) = '//' then Delete(S, 1, 2);
  for I := 1 to Length(S) do
    if S[I] in ['/', '?', '#'] then begin SetLength(S, I - 1); Break; end;
  P := LastDelimiter('@', S);
  if P > 0 then Delete(S, 1, P);
  P := Pos(':', S);
  if P > 0 then begin
    Port := Copy(S, P + 1, MaxInt);
    if (Port = '') or (Length(Port) > 5) then Exit;
    for I := 1 to Length(Port) do if not (Port[I] in ['0'..'9']) then Exit;
    if not TryStrToInt(Port, N) or (N < 1) or (N > 65535) then Exit;
    SetLength(S, P - 1);
  end;
  S := StringReplace(S, '。', '.', [rfReplaceAll]);
  S := StringReplace(S, '．', '.', [rfReplaceAll]);
  if (S <> '') and (S[Length(S)] = '.') then Delete(S, Length(S), 1);
  if S = '' then Exit;
  U := UTF8Decode(S);
  A := '';
  N := WinIdnToAscii(2, PWideChar(U), Length(U), nil, 0); // STD3 ASCII rules
  if N <= 0 then Exit;
  SetLength(A, N);
  if WinIdnToAscii(2, PWideChar(U), Length(U), PWideChar(A), N) <> N then Exit;
  S := LowerCase(UTF8Encode(A));
  if Length(S) > 253 then Exit;
  R := TRegExpr.Create;
  try
    R.Expression := '^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+' +
      '([a-z]{2,63}|xn--[a-z0-9]([a-z0-9-]{0,56}[a-z0-9])?)$';
    if R.Exec(S) then Result := S;
  finally R.Free; end;
end;

procedure ExtractDomains(const Input: string; Domains, Rejected: TStrings;
  out Duplicates: Integer);
var
  R: TRegExpr;
  Seen: TStringList;
  S, Token, Domain: string;
begin
  Domains.Clear;
  Rejected.Clear;
  Duplicates := 0;
  S := StringReplace(Input, '，', ' ', [rfReplaceAll]);
  S := StringReplace(S, '；', ' ', [rfReplaceAll]);
  S := StringReplace(S, #$C2#$A0, ' ', [rfReplaceAll]);
  R := TRegExpr.Create;
  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    Seen.CaseSensitive := False;
    R.Expression := '[^\s,;<>"'']+';
    if R.Exec(S) then repeat
      Token := R.Match[0];
      Domain := NormalizeDomain(Token);
      if Domain = '' then Rejected.Add(Token)
      else if Seen.IndexOf(Domain) >= 0 then Inc(Duplicates)
      else begin
        if Domains.Count >= MaxDomains then
          raise Exception.CreateFmt('一次最多查询 %d 个域名，请分批粘贴。', [MaxDomains]);
        Seen.Add(Domain);
        Domains.Add(Domain);
      end;
    until not R.ExecNext;
  finally Seen.Free; R.Free; end;
end;

function ParseIPv4(const S: string; out Address: DWORD): Boolean;
var
  Parts: TStringList;
  I, J, N: Integer;
begin
  Result := False;
  Address := 0;
  Parts := TStringList.Create;
  try
    Parts.StrictDelimiter := True;
    Parts.Delimiter := '.';
    Parts.DelimitedText := S;
    if Parts.Count <> 4 then Exit;
    for I := 0 to 3 do begin
      if (Parts[I] = '') or (Length(Parts[I]) > 3) then Exit;
      for J := 1 to Length(Parts[I]) do
        if not (Parts[I][J] in ['0'..'9']) then Exit;
      if not TryStrToInt(Parts[I], N) or (N < 0) or (N > 255) then Exit;
      Address := Address or (DWORD(N) shl (I * 8));
    end;
    Result := True;
  finally Parts.Free; end;
end;

function TypeName(AType: Word): string;
begin
  case AType of
    1: Result := 'A'; 28: Result := 'AAAA'; 5: Result := 'CNAME';
    15: Result := 'MX'; 2: Result := 'NS'; 16: Result := 'TXT';
    6: Result := 'SOA';
    else Result := IntToStr(AType);
  end;
end;

function WideText(P: PWideChar): string;
begin
  if P = nil then Result := '' else Result := UTF8Encode(UnicodeString(P));
end;

function RecordValue(R: PDnsRecord): string;
var I: Integer; P: PPointer;
begin
  Result := '';
  case R^.Kind of
    1: Result := Format('%d.%d.%d.%d', [R^.IPv4 and 255,
      (R^.IPv4 shr 8) and 255, (R^.IPv4 shr 16) and 255, (R^.IPv4 shr 24) and 255]);
    28: for I := 0 to 7 do begin
      if I > 0 then Result := Result + ':';
      Result := Result + LowerCase(IntToHex((Word(R^.IPv6[I*2]) shl 8) or R^.IPv6[I*2+1], 1));
    end;
    2, 5: Result := WideText(R^.Target);
    15: Result := IntToStr(R^.Preference) + ' ' + WideText(R^.Exchange);
    16: begin
      P := @R^.TextFirst;
      for I := 0 to Integer(R^.TextCount) - 1 do begin
        Result := Result + WideText(PWideChar(P^));
        Inc(P);
      end;
    end;
    6: Result := Format('%s %s serial=%d refresh=%d retry=%d expire=%d minimum=%d',
      [WideText(R^.PrimaryServer), WideText(R^.Administrator), Int64(R^.Serial),
       Int64(R^.Refresh), Int64(R^.Retry), Int64(R^.Expire), Int64(R^.MinimumTTL)]);
  end;
  Result := StringReplace(Result, #13, '\r', [rfReplaceAll]);
  Result := StringReplace(Result, #10, '\n', [rfReplaceAll]);
  Result := StringReplace(Result, #9, '\t', [rfReplaceAll]);
end;

function DnsError(Code: LongInt): string;
var Buffer: array[0..2047] of WideChar; N: DWORD;
begin
  case Code of
    9003: Result := '域名不存在 (NXDOMAIN)';
    9501: Result := '无此类型记录';
    9002: Result := 'DNS 服务器失败 (SERVFAIL)';
    9005: Result := 'DNS 服务器拒绝 (REFUSED)';
    1460, 10060: Result := '查询超时';
    1231, 10051: Result := '网络不可达';
    else begin
      N := FormatMessageW(FORMAT_MESSAGE_FROM_SYSTEM or FORMAT_MESSAGE_IGNORE_INSERTS,
        nil, Code, 0, @Buffer[0], Length(Buffer), nil);
      Result := string('查询失败：');
      if N > 0 then Result := Result + Trim(UTF8Encode(UnicodeString(PWideChar(@Buffer[0]))))
      else Result := Result + IntToStr(Code);
    end;
  end;
end;

function QueryDns(const Domain: string; AType: Word; const Server: string;
  Bypass: Boolean): TQueryResult;
var
  Records, R: PDnsRecord;
  Servers: TServerList;
  ServerPointer: Pointer;
  Options: DWORD;
  StartTime: QWord;
  Name: UnicodeString;
  Value: string;
  Found: Boolean;
begin
  Result := Default(TQueryResult);
  Result.Domain := Domain;
  Result.Kind := TypeName(AType);
  StartTime := GetTickCount64;
  Records := nil;
  ServerPointer := nil;
  Options := DnsNoHostsFile;
  if Bypass then Options := Options or DnsBypassCache;
  if Server <> '' then begin
    if not ParseIPv4(Server, Servers.Address) then
      raise Exception.Create('DNS 服务器需要填写 IPv4 地址。');
    Servers.Count := 1;
    ServerPointer := @Servers;
    Options := Options or DnsWireOnly;
  end;
  Name := UTF8Decode(Domain + '.'); // absolute DNS name: avoid search suffixes
  try
    Result.ErrorCode := WinDnsQuery(PWideChar(Name), AType, Options,
      ServerPointer, Records, nil);
    if Result.ErrorCode <> 0 then begin
      Result.Status := DnsError(Result.ErrorCode);
      Result.Details := Result.Status + string('；错误码 ') + IntToStr(Result.ErrorCode);
      Exit;
    end;
    Found := False;
    R := Records;
    while R <> nil do begin
      if ((R^.Flags and 3) = 1) and ((R^.Kind = AType) or (R^.Kind = 5)) then begin
        Value := RecordValue(R);
        if R^.Kind = AType then begin
          Found := True;
          if R^.Kind in [1, 28] then Result.Addresses := Result.Addresses + Value + LineEnding;
        end;
        if Result.Answer <> '' then begin
          Result.Answer := Result.Answer + ' ; ';
          Result.TTL := Result.TTL + ' / ';
        end;
        Result.Answer := Result.Answer + TypeName(R^.Kind) + ' ' + Value;
        Result.TTL := Result.TTL + IntToStr(R^.TTL);
        Result.Details := Result.Details + Format('%s  %s  TTL=%d 秒  %s',
          [WideText(R^.Name), TypeName(R^.Kind), R^.TTL, Value]) + LineEnding;
      end;
      R := R^.Next;
    end;
    Result.Success := Found;
    if Found then Result.Status := '成功' else begin
      Result.Status := '无此类型记录';
      Result.Details := Result.Status + LineEnding + Result.Details;
    end;
  finally
    if Records <> nil then WinDnsFree(Records, 1);
    Result.Elapsed := GetTickCount64 - StartTime;
  end;
end;

constructor TDnsWorker.Create(ABatch: TDnsBatch);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FBatch := ABatch;
end;

procedure TDnsWorker.Execute;
var I: Integer; Domain: string; R: TQueryResult;
begin
  try
    while FBatch.Take(I, Domain) do begin
      try
        R := QueryDns(Domain, FBatch.FType, FBatch.FServer, FBatch.FBypass);
      except on E: Exception do begin
        R := Default(TQueryResult);
        R.Domain := Domain;
        R.Kind := TypeName(FBatch.FType);
        R.Status := '查询异常';
        R.Details := E.Message;
      end; end;
      FBatch.StoreResult(I, R);
    end;
  finally FBatch.WorkerDone(True); end;
end;

constructor TDnsGeoWorker.Create(ABatch: TDnsBatch);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FBatch := ABatch;
end;

procedure TDnsGeoWorker.Execute;
var Index, I: Integer; R: TQueryResult; IPs: TStringList; S, Location: string;
begin
  IPs := TStringList.Create;
  try
    while FBatch.TakeGeo(Index, R) do begin
      S := '';
      try
        IPs.Text := R.Addresses;
        for I := 0 to IPs.Count - 1 do begin
          if IPs[I] = '' then Continue;
          if FBatch.IsCancelled then Location := '已取消'
          else Location := FBatch.FGeoLookup.Lookup(IPs[I]).Text;
          if S <> '' then S := S + ' ; ';
          S := S + IPs[I] + string(' → ') + Location;
        end;
      except on E: Exception do S := '位置查询失败'; end;
      FBatch.StoreGeography(Index, S);
    end;
  finally IPs.Free; FBatch.WorkerDone(False); end;
end;

constructor TDnsBatch.Create(Domains: TStrings; AType: Word;
  const Server: string; Bypass: Boolean; WorkerCount: Integer; GeoLookup: TGeoLookup);
var I: Integer;
begin
  FLock := TCriticalSection.Create;
  FType := AType;
  FServer := Server;
  FBypass := Bypass;
  if AType in [1, 28] then FGeoLookup := GeoLookup;
  SetLength(FJobs, Domains.Count);
  for I := 0 to Domains.Count - 1 do begin
    FJobs[I].Result.Domain := Domains[I];
    FJobs[I].Result.Kind := TypeName(AType);
    FJobs[I].Result.Status := '等待查询';
    if FGeoLookup <> nil then FJobs[I].Result.Geography := '等待 DNS'
    else if AType in [1, 28] then FJobs[I].Result.Geography := '未启用'
    else FJobs[I].Result.Geography := '仅适用于 A / AAAA';
  end;
  if WorkerCount < 1 then WorkerCount := 1;
  if WorkerCount > Domains.Count then WorkerCount := Domains.Count;
  FDnsActive := WorkerCount;
  if FGeoLookup <> nil then SetLength(FWorkers, WorkerCount + 1)
  else SetLength(FWorkers, WorkerCount);
  // Allocate all suspended workers first so construction is exception safe.
  for I := 0 to WorkerCount - 1 do FWorkers[I] := TDnsWorker.Create(Self);
  if FGeoLookup <> nil then FWorkers[WorkerCount] := TDnsGeoWorker.Create(Self);
  FActive := Length(FWorkers);
  for I := 0 to High(FWorkers) do FWorkers[I].Start;
end;

destructor TDnsBatch.Destroy;
var I: Integer;
begin
  Cancel;
  for I := 0 to High(FWorkers) do if FWorkers[I] <> nil then begin
    if FWorkers[I].Suspended then FWorkers[I].Start;
    FWorkers[I].WaitFor;
    FWorkers[I].Free;
  end;
  FLock.Free;
  inherited Destroy;
end;

function TDnsBatch.Take(out Index: Integer; out Domain: string): Boolean;
begin
  FLock.Acquire;
  try
    Result := not FCancel and (FNext < Length(FJobs));
    if not Result then Exit;
    Index := FNext;
    Inc(FNext);
    Domain := FJobs[Index].Result.Domain;
    FJobs[Index].State := 1;
    FJobs[Index].Result.Status := '正在查询';
  finally FLock.Release; end;
end;

procedure TDnsBatch.StoreResult(Index: Integer; const Value: TQueryResult);
begin
  FLock.Acquire;
  try
    FJobs[Index].Result := Value;
    FJobs[Index].State := 2;
    if FGeoLookup = nil then begin
      if FType in [1, 28] then FJobs[Index].Result.Geography := '未启用'
      else FJobs[Index].Result.Geography := '仅适用于 A / AAAA';
    end else if Value.Addresses = '' then FJobs[Index].Result.Geography := '无 IP 地址'
    else if FCancel then FJobs[Index].Result.Geography := '已取消'
    else begin
      FJobs[Index].State := 4;
      FJobs[Index].Result.Geography := '等待位置查询';
    end;
  finally FLock.Release; end;
end;

function TDnsBatch.IsCancelled: Boolean;
begin
  FLock.Acquire;
  try Result := FCancel; finally FLock.Release; end;
end;

function TDnsBatch.TakeGeo(out Index: Integer; out Value: TQueryResult): Boolean;
var I: Integer;
begin
  Result := False;
  repeat
    FLock.Acquire;
    try
      if FCancel then Exit;
      for I := 0 to High(FJobs) do if FJobs[I].State = 4 then begin
        Index := I;
        Value := FJobs[I].Result;
        FJobs[I].State := 5;
        FJobs[I].Result.Geography := '正在查询位置';
        Exit(True);
      end;
      if FDnsActive = 0 then Exit;
    finally FLock.Release; end;
    Sleep(25);
  until False;
end;

procedure TDnsBatch.StoreGeography(Index: Integer; const Value: string);
begin
  FLock.Acquire;
  try
    FJobs[Index].Result.Geography := Value;
    FJobs[Index].State := 2;
  finally FLock.Release; end;
end;

procedure TDnsBatch.WorkerDone(IsDns: Boolean);
begin
  FLock.Acquire;
  try
    Dec(FActive);
    if IsDns then Dec(FDnsActive);
  finally FLock.Release; end;
end;

procedure TDnsBatch.Cancel;
var I: Integer;
begin
  if FLock = nil then Exit;
  FLock.Acquire;
  try
    FCancel := True;
    for I := 0 to High(FJobs) do begin
      if FJobs[I].State = 0 then begin
        FJobs[I].State := 3;
        FJobs[I].Result.Status := '已取消';
        FJobs[I].Result.Geography := '已取消';
      end else if FJobs[I].State = 4 then begin
        FJobs[I].State := 2;
        FJobs[I].Result.Geography := '已取消';
      end;
    end;
  finally FLock.Release; end;
end;

function TDnsBatch.Snapshot(out Done: Boolean): TJobs;
begin
  FLock.Acquire;
  try Result := Copy(FJobs); Done := FActive = 0;
  finally FLock.Release; end;
end;

function CsvCell(const S: string): string;
var T: string;
begin
  T := S;
  if (T <> '') and (T[1] in ['=', '+', '-', '@', #9, #13]) then T := '''' + T;
  Result := '"' + StringReplace(T, '"', '""', [rfReplaceAll]) + '"';
end;

function QueryDetails(const Value: TQueryResult): string;
begin
  Result := Value.Details;
  if Value.Geography <> '' then Result := Result + LineEnding +
    string('IP 地理位置（ipwho.is；CDN 可能为边缘节点）：') + LineEnding + Value.Geography;
end;

function ResultsText(const Jobs: TJobs; CSV: Boolean): string;
var I, J: Integer; Fields: array[0..8] of string; Sep: string;
begin
  if CSV then Sep := ',' else Sep := #9;
  Result := string('域名') + Sep + string('类型') + Sep + string('状态') + Sep +
    string('解析结果') + Sep + string('IP 地理位置') + Sep + string('TTL(秒)') + Sep + string('耗时(ms)') + Sep +
    string('错误码') + Sep + string('详细记录') + #13#10;
  for I := 0 to High(Jobs) do begin
    Fields[0] := Jobs[I].Result.Domain;
    Fields[1] := Jobs[I].Result.Kind;
    Fields[2] := Jobs[I].Result.Status;
    Fields[3] := Jobs[I].Result.Answer;
    Fields[4] := Jobs[I].Result.Geography;
    Fields[5] := Jobs[I].Result.TTL;
    Fields[6] := IntToStr(Jobs[I].Result.Elapsed);
    Fields[7] := IntToStr(Jobs[I].Result.ErrorCode);
    Fields[8] := Trim(QueryDetails(Jobs[I].Result));
    for J := 0 to High(Fields) do begin
      if J > 0 then Result := Result + Sep;
      if CSV then Result := Result + CsvCell(Fields[J])
      else Result := Result + StringReplace(StringReplace(Fields[J], #13, '',
        [rfReplaceAll]), #10, ' | ', [rfReplaceAll]);
    end;
    Result := Result + #13#10;
  end;
end;

procedure SaveUtf8(const FileName, Content: string; BOM: Boolean);
const UTF8BOM: array[0..2] of Byte = ($EF, $BB, $BF);
var F: TFileStream;
begin
  F := TFileStream.Create(FileName, fmCreate);
  try
    if BOM then F.WriteBuffer(UTF8BOM, 3);
    if Content <> '' then F.WriteBuffer(Content[1], Length(Content));
  finally F.Free; end;
end;

end.
