program DomainDns;

{$mode objfpc}{$H+}

uses Interfaces, Forms, main_form;

{$R *.res}

begin
  RequireDerivedFormResource := False;
  Application.Scaled := True;
  Application.Initialize;
  Application.MainFormOnTaskBar := True;
  Application.Title := '批量域名 DNS 查询';
  Application.CreateForm(TMainForm, MainForm);
  Application.Run;
end.
