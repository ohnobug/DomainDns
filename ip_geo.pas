unit ip_geo;

{$mode objfpc}{$H+}{$codepage utf8}

interface

uses Classes, SysUtils, Windows, SyncObjs;

type
  TGeoResult = record
    Success: Boolean;
    Text: string;
    RetryAfter: Cardinal;
  end;
  TGeoFetch = function(const IP: string): TGeoResult;
  TGeoCacheEntry = record
    IP: string;
    Value: TGeoResult;
    Expires: QWord;
  end;
  TGeoLookup = class
  private
    FLock: TCriticalSection;
    FCache: array of TGeoCacheEntry;
    FFetch: TGeoFetch;
    FUnavailableUntil: QWord;
    FUnavailableText: string;
  public
    constructor Create(AFetch: TGeoFetch = nil);
    destructor Destroy; override;
    function Lookup(const IP: string): TGeoResult;
  end;

function NormalizeIP(const IP: string; out PublicAddress: Boolean): string;
function ParseGeoResponse(const IP, JSON: string; HTTPStatus: DWORD): TGeoResult;
function FetchGeo(const IP: string): TGeoResult;

implementation

uses WinHTTP, fpjson, jsonparser;

function InetPtonW(Family: Integer; Text: PWideChar; Address: Pointer): Integer;
  stdcall; external 'ws2_32.dll' name 'InetPtonW';
// The bundled FPC WinHTTP unit misspells this declaration as WinHttpSetTimes.
function SetHttpTimeouts(Session: HINTERNET; ResolveMs, ConnectMs, SendMs,
  ReceiveMs: Integer): LongBool; stdcall; external 'winhttp.dll' name 'WinHttpSetTimeouts';

function NormalizeIP(const IP: string; out PublicAddress: Boolean): string;
var B: array[0..15] of Byte; U: UnicodeString; I: Integer; Mapped: Boolean;
begin
  Result := '';
  PublicAddress := False;
  U := UTF8Decode(IP);
  if (IP = '') or (Pos(#0, IP) > 0) then Exit;
  FillChar(B, SizeOf(B), 0);
  if InetPtonW(2, PWideChar(U), @B[0]) = 1 then begin
    Result := Format('%d.%d.%d.%d', [B[0], B[1], B[2], B[3]]);
    PublicAddress := not ((B[0] in [0, 10, 127]) or (B[0] >= 224) or
      ((B[0] = 100) and (B[1] in [64..127])) or
      ((B[0] = 169) and (B[1] = 254)) or
      ((B[0] = 172) and (B[1] in [16..31])) or
      ((B[0] = 192) and ((B[1] = 168) or ((B[1] = 0) and (B[2] in [0, 2])))) or
      ((B[0] = 198) and ((B[1] in [18, 19]) or ((B[1] = 51) and (B[2] = 100)))) or
      ((B[0] = 203) and (B[1] = 0) and (B[2] = 113)));
  end else if InetPtonW(23, PWideChar(U), @B[0]) = 1 then begin
    Mapped := (B[10] = 255) and (B[11] = 255);
    for I := 0 to 9 do Mapped := Mapped and (B[I] = 0);
    if Mapped then Exit(NormalizeIP(Format('%d.%d.%d.%d',
      [B[12], B[13], B[14], B[15]]), PublicAddress));
    for I := 0 to 7 do begin
      if I > 0 then Result := Result + ':';
      Result := Result + LowerCase(IntToHex((Word(B[I*2]) shl 8) or B[I*2+1], 1));
    end;
    PublicAddress := ((B[0] and $E0) = $20) and
      not ((B[0] = $20) and (B[1] = 1) and (B[2] = $0D) and (B[3] = $B8));
  end;
end;

function CleanField(const S: string): string;
begin
  Result := Trim(StringReplace(StringReplace(StringReplace(S, #13, ' ',
    [rfReplaceAll]), #10, ' ', [rfReplaceAll]), #9, ' ', [rfReplaceAll]));
  if Length(Result) > 512 then raise Exception.Create('Location field too long');
end;

function ParseGeoResponse(const IP, JSON: string; HTTPStatus: DWORD): TGeoResult;
const GeoFields: array[0..2] of string = ('country', 'region', 'city');
var Data, Value: TJSONData; Parts: TStringList; Key, S: string; IsPublic: Boolean;
begin
  Result := Default(TGeoResult);
  if HTTPStatus = 429 then begin
    Result.Text := '位置服务今日额度已用完';
    Result.RetryAfter := 86400;
    Exit;
  end;
  if HTTPStatus <> 200 then begin
    Result.Text := string('位置查询失败：HTTP ') + IntToStr(HTTPStatus);
    Result.RetryAfter := 30;
    Exit;
  end;
  Data := nil;
  Parts := TStringList.Create;
  try
    try
      Data := GetJSON(JSON);
      if Data.JSONType <> jtObject then raise Exception.Create('Invalid JSON object');
      Value := Data.FindPath('success');
      if (Value = nil) or (Value.JSONType <> jtBoolean) then
        raise Exception.Create('Missing success field');
      if not Value.AsBoolean then begin
        Value := Data.FindPath('message');
        if (Value <> nil) and (Value.JSONType = jtString) then S := CleanField(Value.AsString)
        else S := '未提供原因';
        Result.Text := string('位置查询失败：') + S;
        if Pos('limit', LowerCase(S)) > 0 then Result.RetryAfter := 86400;
        Exit;
      end;
      Value := Data.FindPath('ip');
      if (Value = nil) or (Value.JSONType <> jtString) or
        (NormalizeIP(Value.AsString, IsPublic) <> NormalizeIP(IP, IsPublic)) then
        raise Exception.Create('Response IP does not match');
      for Key in GeoFields do begin
        Value := Data.FindPath(Key);
        if (Value = nil) or (Value.JSONType = jtNull) then Continue;
        if Value.JSONType <> jtString then raise Exception.Create('Invalid location field');
        S := CleanField(Value.AsString);
        if (S <> '') and (Parts.IndexOf(S) < 0) then Parts.Add(S);
      end;
      if Parts.Count = 0 then begin Result.Text := '未提供地理位置'; Exit; end;
      Result.Text := Parts[0];
      for Key in Parts do if Key <> Parts[0] then Result.Text := Result.Text + ' / ' + Key;
      Value := Data.FindPath('connection.isp');
      if (Value <> nil) and (Value.JSONType = jtString) and (Trim(Value.AsString) <> '') then
        Result.Text := Result.Text + ' (' + CleanField(Value.AsString) + ')';
      Result.Success := True;
    except
      on E: Exception do begin
        Result.Text := '位置服务返回无效数据';
        Result.RetryAfter := 30;
      end;
    end;
  finally Parts.Free; Data.Free; end;
end;

function FetchGeo(const IP: string): TGeoResult;
var Session, Connection, Request: HINTERNET; Path: UnicodeString;
  Status, Size, Count, Options: DWORD; Body: string;
  Buffer: array[0..4095] of Byte; Started: QWord;

  procedure Require(OK: Boolean);
  begin
    if not OK then raise EOSError.CreateFmt('WinHTTP %d', [GetLastError]);
  end;

begin
  Result := Default(TGeoResult);
  Session := nil; Connection := nil; Request := nil;
  Started := GetTickCount64;
  try
    try
      Session := WinHttpOpen('DomainDns/1.1', WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, nil, nil, 0);
      Require(Session <> nil);
      Require(SetHttpTimeouts(Session, 3000, 3500, 3500, 5000));
      Options := 1;
      Require(WinHttpSetOption(Session, WINHTTP_OPTION_CONNECT_RETRIES, @Options, SizeOf(Options)));
      Connection := WinHttpConnect(Session, 'ipwho.is', 443, 0);
      Require(Connection <> nil);
      Path := UTF8Decode('/' + IP + '?lang=zh-CN&fields=success,message,ip,country,region,city,connection.isp');
      Request := WinHttpOpenRequest(Connection, 'GET', PWideChar(Path), nil, nil, nil, WINHTTP_FLAG_SECURE);
      Require(Request <> nil);
      Options := WINHTTP_DISABLE_COOKIES or WINHTTP_DISABLE_REDIRECTS or WINHTTP_DISABLE_AUTHENTICATION;
      Require(WinHttpSetOption(Request, WINHTTP_OPTION_DISABLE_FEATURE, @Options, SizeOf(Options)));
      Require(WinHttpSendRequest(Request, nil, 0, nil, 0, 0, 0));
      Require(WinHttpReceiveResponse(Request, nil));
      Size := SizeOf(Status);
      Require(WinHttpQueryHeaders(Request, WINHTTP_QUERY_STATUS_CODE or WINHTTP_QUERY_FLAG_NUMBER,
        nil, @Status, @Size, nil));
      Body := '';
      repeat
        if GetTickCount64 - Started > 12000 then raise Exception.Create('Location request timeout');
        Count := 0;
        Require(WinHttpReadData(Request, @Buffer[0], SizeOf(Buffer), @Count));
        if Length(Body) + Count > 32768 then raise Exception.Create('Location response too large');
        if Count > 0 then begin
          Size := Length(Body);
          SetLength(Body, Size + Count);
          Move(Buffer[0], Body[Size + 1], Count);
        end;
      until Count = 0;
      Result := ParseGeoResponse(IP, Body, Status);
    except
      on E: Exception do begin
        Result.Text := '位置查询失败（网络或服务不可用）';
        Result.RetryAfter := 30;
      end;
    end;
  finally
    if Request <> nil then WinHttpCloseHandle(Request);
    if Connection <> nil then WinHttpCloseHandle(Connection);
    if Session <> nil then WinHttpCloseHandle(Session);
  end;
end;

constructor TGeoLookup.Create(AFetch: TGeoFetch);
begin
  FLock := TCriticalSection.Create;
  if Assigned(AFetch) then FFetch := AFetch else FFetch := @FetchGeo;
end;

destructor TGeoLookup.Destroy;
begin FLock.Free; inherited Destroy; end;

function TGeoLookup.Lookup(const IP: string): TGeoResult;
var Normalized: string; PublicAddress: Boolean; I, Index: Integer; NowTick: QWord;
begin
  Result := Default(TGeoResult);
  Normalized := NormalizeIP(IP, PublicAddress);
  if Normalized = '' then begin Result.Text := '无效 IP'; Exit; end;
  if not PublicAddress then begin Result.Text := '内网 / 保留地址'; Exit; end;
  FLock.Acquire;
  try
    NowTick := GetTickCount64;
    Index := -1;
    for I := 0 to High(FCache) do if FCache[I].IP = Normalized then begin
      if FCache[I].Expires > NowTick then Exit(FCache[I].Value);
      Index := I;
      Break;
    end;
    if FUnavailableUntil > NowTick then begin Result.Text := FUnavailableText; Exit; end;
    try Result := FFetch(Normalized);
    except on E: Exception do begin
      Result.Text := '位置查询失败（网络或服务不可用）';
      Result.RetryAfter := 30;
    end; end;
    NowTick := GetTickCount64;
    if Result.RetryAfter > 0 then begin
      FUnavailableUntil := NowTick + QWord(Result.RetryAfter) * 1000;
      FUnavailableText := Result.Text;
    end;
    if Index < 0 then begin Index := Length(FCache); SetLength(FCache, Index + 1); end;
    FCache[Index].IP := Normalized;
    FCache[Index].Value := Result;
    if Result.Success then FCache[Index].Expires := NowTick + 86400000
    else FCache[Index].Expires := NowTick + 30000;
  finally FLock.Release; end;
end;

end.
