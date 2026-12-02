program core_tests;

{$mode objfpc}{$H+}{$codepage utf8}

uses Classes, SysUtils, Windows, dns_core, ip_geo;

var Checks: Integer = 0;
  GeoCalls, GeoMockMode: Integer;

const TestDomains = 'example.com' + LineEnding + 'example.net' + LineEnding + 'example.org';

function MockGeoFetch(const IP: string): TGeoResult;
begin
  Inc(GeoCalls);
  Result := Default(TGeoResult);
  case GeoMockMode of
    1: begin Result.Text := 'quota'; Result.RetryAfter := 86400; end;
    2: raise Exception.Create('mock network error');
    3: begin Sleep(200); Result.Text := 'mock-' + IP; Result.Success := True; end;
    else begin Result.Text := 'mock-' + IP; Result.Success := True; end;
  end;
end;

procedure Check(OK: Boolean; const Message: string);
begin
  Inc(Checks);
  if not OK then raise Exception.Create('FAIL: ' + Message);
end;

procedure ExpectDomain(const Input, Expected: string);
var Actual: string;
begin
  Actual := NormalizeDomain(Input);
  Check(Actual = Expected, 'extract [' + Input + '] expected [' + Expected + '] got [' + Actual + ']');
end;

procedure ExtractionTests;
var D, Bad: TStringList; Duplicates, I: Integer; IP: DWORD; S: string;
begin
  ExpectDomain('example.com', 'example.com');
  ExpectDomain('HTTPS://WWW.Example.COM:443/a?b=x#top', 'www.example.com');
  ExpectDomain('example.com/path?next=evil.org', 'example.com');
  ExpectDomain('//sub.example.com:8080/', 'sub.example.com');
  ExpectDomain('https://user:pass@sub.example.com:443/', 'sub.example.com');
  ExpectDomain('https://example.com./', 'example.com');
  ExpectDomain('(example.com)', 'example.com');
  ExpectDomain('service.example.com.br', 'service.example.com.br');
  ExpectDomain('https://例子.测试/路径', 'xn--fsqu00a.xn--0zwm56d');
  ExpectDomain('例子。测试。', 'xn--fsqu00a.xn--0zwm56d');
  ExpectDomain('https://xn--fsqu00a.xn--0zwm56d/', 'xn--fsqu00a.xn--0zwm56d');
  ExpectDomain('http://localhost/example.com', '');
  ExpectDomain('127.0.0.1', '');
  ExpectDomain('http://[::1]/example.com', '');
  ExpectDomain('bad_domain.com', '');
  ExpectDomain('-example.com', '');
  ExpectDomain('example-.com', '');
  ExpectDomain('example..com', '');
  ExpectDomain('example.com:abc', '');
  ExpectDomain('example.com:65536', '');
  ExpectDomain('example.com:', '');
  ExpectDomain('example.com:0', '');
  ExpectDomain('example.com:65535', 'example.com');
  ExpectDomain('https:///example.com', '');
  ExpectDomain('https://bad_host.com/a.example.com', '');
  ExpectDomain(StringOfChar('a', 63) + '.com', StringOfChar('a', 63) + '.com');
  ExpectDomain(StringOfChar('a', 64) + '.com', '');
  D := TStringList.Create;
  Bad := TStringList.Create;
  try
    ExtractDomains('https://Example.com/a' + #13#10#13#10 +
      'EXAMPLE.COM; sub.example.com，foo.org' + #9 + 'bad_host.com', D, Bad, Duplicates);
    Check(D.Count = 3, 'mixed separators');
    Check(D[0] = 'example.com', 'preserve order');
    Check(D[1] = 'sub.example.com', 'preserve subdomains');
    Check(Duplicates = 1, 'case insensitive dedupe');
    Check((Bad.Count = 1) and (Bad[0] = 'bad_host.com'), 'report rejected token');
    ExtractDomains(TestDomains, D, Bad, Duplicates);
    Check((D.Count = 3) and (Bad.Count = 0), 'multiline domain extraction');
    ExtractDomains(' ' + #13#10#9, D, Bad, Duplicates);
    Check((D.Count = 0) and (Bad.Count = 0), 'empty input');
    S := '';
    for I := 0 to MaxDomains do S := S + 'test' + IntToStr(I) + '.example.com' + #10;
    try
      ExtractDomains(S, D, Bad, Duplicates);
      Check(False, 'domain limit should reject oversized input');
    except on E: Exception do Check(Pos('5000', E.Message) > 0, 'explicit domain limit'); end;
  finally Bad.Free; D.Free; end;
  Check(ParseIPv4('1.2.3.4', IP) and (IP = $04030201), 'DNS IPv4 byte order');
  Check(not ParseIPv4('1.2.3.256', IP), 'reject out of range IPv4');
  Check(not ParseIPv4('1.2.3', IP), 'reject missing IPv4 octet');
  Check(not ParseIPv4('1.2.3.-1', IP), 'reject signed IPv4');
  Check(not ParseIPv4('1.2.3. 4', IP), 'reject whitespace IPv4');
end;

procedure ExportTests;
var Jobs: TJobs; S: string;
begin
  Check(CsvCell('a,"b"') = '"a,""b"""', 'CSV quote escaping');
  Check(CsvCell('=1+1') = '"''=1+1"', 'CSV formula protection');
  SetLength(Jobs, 1);
  Jobs[0].Result.Domain := 'example.com';
  Jobs[0].Result.Kind := 'TXT';
  Jobs[0].Result.Status := '成功';
  Jobs[0].Result.Answer := 'TXT a,"b"';
  Jobs[0].Result.Geography := '1.2.3.4 → 中国 / 北京 (Example ISP)';
  Jobs[0].Result.Details := 'record1' + #13#10 + 'record2';
  S := ResultsText(Jobs, True);
  Check(Pos('"TXT a,""b"""', S) > 0, 'CSV record escaping');
  Check(Pos('"record1' + #13#10 + 'record2', S) > 0, 'CSV multiline details');
  Check(Pos('"1.2.3.4', S) > 0, 'CSV geolocation column');
  Check(Pos('Example ISP', QueryDetails(Jobs[0].Result)) > 0, 'geolocation in details');
  S := ResultsText(Jobs, False);
  Check(Pos('record1 | record2', S) > 0, 'clipboard one row per domain');
end;

procedure GeolocationTests;
const SampleJSON = '{"success":true,"ip":"1.1.1.1","country":"中国",' +
  '"region":"北京","city":"北京","connection":{"isp":"Example ISP"}}';
  SpecialIPs: array[0..13] of string = ('10.0.0.1', '127.0.0.1', '172.16.1.2',
    '192.168.1.1', '169.254.0.1', '100.64.0.1', '224.1.1.1', '192.0.2.1', '::1',
    'fc00::1', 'fe80::1', 'ff02::1', '2001:db8::1', '::ffff:192.168.1.1');
var R: TGeoResult; G: TGeoLookup; PublicAddress: Boolean; S: string;
begin
  Check(NormalizeIP('1.1.1.1', PublicAddress) = '1.1.1.1', 'normalize IPv4');
  Check(PublicAddress, 'public IPv4');
  Check(NormalizeIP('2606:4700::1111', PublicAddress) = '2606:4700:0:0:0:0:0:1111', 'normalize IPv6');
  Check(PublicAddress, 'public IPv6');
  for S in SpecialIPs do begin
    Check(NormalizeIP(S, PublicAddress) <> '', 'valid special IP ' + S);
    Check(not PublicAddress, 'private/reserved range ' + S);
  end;
  Check(NormalizeIP('1.2.3.999', PublicAddress) = '', 'invalid IP');
  Check(NormalizeIP('1.1.1.1/evil', PublicAddress) = '', 'URL injection rejected');
  Check(NormalizeIP('1.1.1.1' + #0 + 'evil', PublicAddress) = '', 'embedded null rejected');
  R := ParseGeoResponse('1.1.1.1', SampleJSON, 200);
  Check(R.Success, 'parse geolocation success');
  Check(R.Text = string('中国 / 北京 (Example ISP)'), 'Chinese fields and duplicate place names');
  Check(not ParseGeoResponse('8.8.8.8', SampleJSON, 200).Success, 'reject mismatched response IP');
  Check(not ParseGeoResponse('1.1.1.1', '{broken', 200).Success, 'malformed JSON');
  Check(not ParseGeoResponse('1.1.1.1', '[]', 200).Success, 'unexpected JSON type');
  Check(not ParseGeoResponse('1.1.1.1', '{}', 200).Success, 'missing success flag');
  Check(not ParseGeoResponse('1.1.1.1', '{"success":true,"ip":"1.1.1.1"}', 200).Success, 'empty location');
  Check(not ParseGeoResponse('1.1.1.1', '{"success":false,"message":"Reserved range"}', 200).Success,
    'application error on HTTP 200');
  R := ParseGeoResponse('1.1.1.1', '', 429);
  Check(not R.Success and (R.RetryAfter = 86400), 'HTTP rate limit');
  Check(not ParseGeoResponse('1.1.1.1', '', 503).Success, 'HTTP service failure');
  GeoCalls := 0; GeoMockMode := 0;
  G := TGeoLookup.Create(@MockGeoFetch);
  try
    Check(G.Lookup('1.1.1.1').Success, 'lookup succeeds');
    Check(G.Lookup('1.1.1.1').Success and (GeoCalls = 1), 'same IP reuses cache');
    G.Lookup('2606:4700::1111'); G.Lookup('2606:4700:0:0:0:0:0:1111');
    Check(GeoCalls = 2, 'equivalent IPv6 addresses reuse cache');
    G.Lookup('192.168.0.1'); G.Lookup('bad-ip');
    Check(GeoCalls = 2, 'private and malformed IP never leave computer');
  finally G.Free; end;
  GeoCalls := 0; GeoMockMode := 1;
  G := TGeoLookup.Create(@MockGeoFetch);
  try
    G.Lookup('1.1.1.1'); R := G.Lookup('8.8.8.8');
    Check((GeoCalls = 1) and not R.Success and (R.Text = 'quota'), 'stop requests when quota exhausted');
  finally G.Free; end;
  GeoCalls := 0; GeoMockMode := 2;
  G := TGeoLookup.Create(@MockGeoFetch);
  try
    R := G.Lookup('1.1.1.1'); G.Lookup('8.8.8.8');
    Check((GeoCalls = 1) and not R.Success, 'network exceptions isolated with backoff');
  finally G.Free; end;
  GeoMockMode := 0;
end;

procedure GeoLiveTests;
var G: TGeoLookup; R: TGeoResult; B: TDnsBatch; D: TStringList;
  Jobs: TJobs; Done, SawDnsBeforeGeo: Boolean; I: Integer; Started: QWord;
begin
  G := TGeoLookup.Create;
  D := TStringList.Create;
  try
    R := G.Lookup('8.8.8.8');
    Check(R.Success, 'live IPv4 geolocation: ' + R.Text);
    WriteLn('8.8.8.8: ', R.Text);
    R := G.Lookup('2606:4700:4700::1111');
    Check(R.Success, 'live IPv6 geolocation: ' + R.Text);
    WriteLn('2606:4700:4700::1111: ', R.Text);
    D.Text := TestDomains;
    B := TDnsBatch.Create(D, 1, '', True, 4, G);
    try
      Started := GetTickCount64;
      repeat
        Sleep(50); Jobs := B.Snapshot(Done);
        if GetTickCount64 - Started > 90000 then raise Exception.Create('Geo batch exceeded 90 seconds');
      until Done;
      for I := 0 to High(Jobs) do begin
        Check(Jobs[I].State = 2, 'geo batch completed');
        Check(Jobs[I].Result.Domain = D[I], 'geo batch preserves order');
        if Jobs[I].Result.Success then Check(Pos(' → ', Jobs[I].Result.Geography) > 0, 'IP/location mapping');
        WriteLn(Jobs[I].Result.Domain, ': ', Jobs[I].Result.Geography);
      end;
      SaveUtf8('tests\geo-live-results.csv', ResultsText(Jobs, True), True);
    finally B.Free; end;
  finally D.Free; G.Free; end;
  GeoCalls := 0; GeoMockMode := 3;
  G := TGeoLookup.Create(@MockGeoFetch);
  D := TStringList.Create;
  try
    D.Add('example.com'); D.Add('example.com');
    B := TDnsBatch.Create(D, 1, '', True, 2, G);
    try
      SawDnsBeforeGeo := False;
      repeat
        Sleep(10); Jobs := B.Snapshot(Done);
        for I := 0 to High(Jobs) do if (Jobs[I].State in [4, 5]) and Jobs[I].Result.Success then
          SawDnsBeforeGeo := True;
      until Done;
      Check(SawDnsBeforeGeo, 'DNS result visible before slow geolocation completes');
      Check(Pos('mock-', Jobs[0].Result.Geography) > 0, 'mock location attached');
      Check(GeoCalls <= 2, 'shared IP lookup deduplicated across domains');
    finally B.Free; end;
    G.Free;
    GeoCalls := 0; GeoMockMode := 2;
    G := TGeoLookup.Create(@MockGeoFetch);
    B := TDnsBatch.Create(D, 1, '', True, 2, G);
    try
      repeat Sleep(10); Jobs := B.Snapshot(Done); until Done;
      for I := 0 to High(Jobs) do begin
        Check(Jobs[I].Result.Success, 'geo service failure preserves DNS success');
        Check(Pos(string('位置查询失败'), Jobs[I].Result.Geography) > 0, 'geo failure displayed separately');
      end;
    finally B.Free; end;
    B := TDnsBatch.Create(D, 1, '', True, 2, G);
    try
      B.Cancel;
      repeat Sleep(10); Jobs := B.Snapshot(Done); until Done;
      for I := 0 to High(Jobs) do Check(Jobs[I].State in [2, 3], 'geo cancellation completes cleanly');
    finally B.Free; end;
  finally D.Free; G.Free; end;
end;

procedure LiveTests;
var
  R: TQueryResult;
  D, Bad: TStringList;
  B: TDnsBatch;
  Jobs: TJobs;
  Done: Boolean;
  I, Dup, Success: Integer;
  Start: QWord;
begin
  R := QueryDns('example.com', 1, '', True);
  Check(R.Success and (Pos('A ', R.Answer) > 0), 'live A record ' + R.Details);
  WriteLn('A: ', R.Answer);
  R := QueryDns('example.com', 28, '', True);
  Check(R.Success and (Pos(':', R.Answer) > 0), 'live AAAA record ' + R.Details);
  WriteLn('AAAA: ', R.Answer);
  R := QueryDns('www.microsoft.com', 5, '', True);
  Check(R.Success and (Pos('CNAME ', R.Answer) > 0), 'live CNAME ' + R.Details);
  R := QueryDns('gmail.com', 15, '', True);
  Check(R.Success and (Pos('MX ', R.Answer) > 0), 'live MX ' + R.Details);
  R := QueryDns('example.com', 2, '', True);
  Check(R.Success and (Pos('NS ', R.Answer) > 0), 'live NS ' + R.Details);
  R := QueryDns('google.com', 16, '', True);
  Check(R.Success and (Pos('TXT ', R.Answer) > 0), 'live TXT ' + R.Details);
  R := QueryDns('example.com', 6, '', True);
  Check(R.Success and (Pos('serial=', R.Answer) > 0), 'live SOA ' + R.Details);
  R := QueryDns('domain-dns-test.invalid', 1, '', True);
  Check(not R.Success and (R.ErrorCode = 9003), 'NXDOMAIN classification');
  R := QueryDns('example.com', 5, '', True);
  Check(not R.Success, 'missing CNAME classification');
  R := QueryDns('example.com', 1, '223.5.5.5', True);
  Check(R.Success, 'explicit DNS server: ' + R.Details);
  D := TStringList.Create;
  Bad := TStringList.Create;
  try
    ExtractDomains(TestDomains, D, Bad, Dup);
    B := TDnsBatch.Create(D, 1, '', True);
    try
      Start := GetTickCount64;
      repeat
        Sleep(50);
        Jobs := B.Snapshot(Done);
        if GetTickCount64 - Start > 90000 then raise Exception.Create('Batch exceeded 90 seconds');
      until Done;
      Success := 0;
      for I := 0 to High(Jobs) do begin
        Check(Jobs[I].State = 2, 'all jobs finish');
        Check(Jobs[I].Result.Domain = D[I], 'stable result ordering');
        if Jobs[I].Result.Success then Inc(Success);
        WriteLn(Jobs[I].Result.Domain, ': ', Jobs[I].Result.Answer, ' [', Jobs[I].Result.ErrorCode, ']');
      end;
      SaveUtf8('tests\dns-live-results.csv', ResultsText(Jobs, True), True);
      WriteLn('Test domains: ', Success, '/', Length(Jobs), ' succeeded');
    finally B.Free; end;
    D.Clear;
    for I := 1 to 100 do D.Add('cancel' + IntToStr(I) + '.invalid');
    B := TDnsBatch.Create(D, 1, '', True, 1);
    try
      B.Cancel;
      repeat Sleep(20); Jobs := B.Snapshot(Done); until Done;
      Check(Jobs[High(Jobs)].State = 3, 'cancellation preserves pending jobs');
      for I := 0 to High(Jobs) do Check(Jobs[I].State in [2, 3], 'cancel no running jobs remain');
    finally B.Free; end;
  finally D.Free; Bad.Free; end;
end;

begin
  SetMultiByteConversionCodePage(CP_UTF8);
  DefaultSystemCodePage := CP_UTF8;
  SetConsoleOutputCP(CP_UTF8);
  try
    ExtractionTests;
    ExportTests;
    GeolocationTests;
    if (ParamCount > 0) and (ParamStr(1) = '--live') then LiveTests;
    if (ParamCount > 0) and (ParamStr(1) = '--geo-live') then GeoLiveTests;
    WriteLn('PASS: ', Checks, ' checks');
  except
    on E: Exception do begin WriteLn(E.Message); DumpExceptionBackTrace(Output); Halt(1); end;
  end;
end.
