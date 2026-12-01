[Setup]
AppId={{APP_ID}}
AppVersion={{APP_VERSION}}
AppName={{DISPLAY_NAME}}
AppPublisher={{PUBLISHER_NAME}}
AppPublisherURL={{PUBLISHER_URL}}
AppSupportURL={{PUBLISHER_URL}}
AppUpdatesURL={{PUBLISHER_URL}}
DefaultDirName={{INSTALL_DIR_NAME}}
DisableProgramGroupPage=yes
OutputDir=.
OutputBaseFilename={{OUTPUT_BASE_FILENAME}}
Compression=lzma
SolidCompression=yes
SetupIconFile={{SETUP_ICON_FILE}}
WizardStyle=modern dark includetitlebar hidebevels
WizardBackColor=#0b1018
WizardImageFile=
WizardSmallImageFile=
DisableWelcomePage=yes
DisableDirPage=no
DisableReadyPage=yes
DisableFinishedPage=no
ShowLanguageDialog=no
PrivilegesRequired=admin
ArchitecturesAllowed={{ARCH}}
ArchitecturesInstallIn64BitMode={{ARCH}}

[Code]
const
  SYNCHRONIZE = $00100000;
  PageColor = $18100B;
  AccentColor = $F96808;
  ControlColor = $292018;

var
  CustomWizard: Boolean;
  PrimaryButton: TBitmapButton;
  CloseButton, CancelAction, BrowseAction, ExitAction: TBitmapButton;
  StepDots: array[0..2] of TNewStaticText;
  ProgressValue: TNewStaticText;
  DesktopShortcut: TNewCheckBox;
  FinishedSymbol: TNewStaticText;
  ProgressTrack: TBitmapImage;
  ProgressPercent: Integer;
  WindowCallback: LongInt;
  InstallerWindow: HWND;
  HeaderWindows: array[0..1] of HWND;

function OpenProcess(dwDesiredAccess: DWORD; bInheritHandle: BOOL; dwProcessId: DWORD): THandle;
  external 'OpenProcess@kernel32.dll stdcall';
function WaitForSingleObject(hHandle: THandle; dwMilliseconds: DWORD): DWORD;
  external 'WaitForSingleObject@kernel32.dll stdcall';
function CloseHandle(hObject: THandle): BOOL;
  external 'CloseHandle@kernel32.dll stdcall';
function SetWindowSubclass(Window: HWND; Callback, Id, Data: LongInt): Boolean;
  external 'SetWindowSubclass@comctl32.dll stdcall';
function RemoveWindowSubclass(Window: HWND; Callback, Id: LongInt): Boolean;
  external 'RemoveWindowSubclass@comctl32.dll stdcall';
function DefSubclassProc(Window: HWND; Message: Cardinal; WParam, LParam: LongInt): LongInt;
  external 'DefSubclassProc@comctl32.dll stdcall';
function GetCursorPos(var Point: TPoint): Boolean;
  external 'GetCursorPos@user32.dll stdcall';
function ScreenToClient(Window: HWND; var Point: TPoint): Boolean;
  external 'ScreenToClient@user32.dll stdcall';
function CreateRoundRectRgn(Left, Top, Right, Bottom, Width, Height: Integer): THandle;
  external 'CreateRoundRectRgn@gdi32.dll stdcall';
function SetWindowRgn(Window: HWND; Region: THandle; Redraw: Boolean): Integer;
  external 'SetWindowRgn@user32.dll stdcall';
function DeleteObject(Obj: THandle): Boolean;
  external 'DeleteObject@gdi32.dll stdcall';

// The app passes /updatefrom=<pid> (windowsUpdateArguments in lib/common)
// and exits on its own, stopping the Core and clearing the system proxy.
function UpdatingAppPid: Integer;
begin
  Result := StrToIntDef(ExpandConstant('{param:updatefrom|0}'), 0);
end;

function IsAppUpdate: Boolean;
begin
  Result := UpdatingAppPid > 0;
end;

procedure Place(Control: TControl; X, Y, W, H: Integer);
begin
  Control.SetBounds(ScaleX(X), ScaleY(Y), ScaleX(W), ScaleY(H));
end;

function LabelAt(Parent: TWinControl; Text: String; X, Y, W, H, Size: Integer; Color: TColor): TNewStaticText;
begin
  Result := TNewStaticText.Create(WizardForm);
  Result.Parent := Parent;
  Result.AutoSize := False;
  Result.Caption := Text;
  Result.Font.Name := 'Segoe UI';
  Result.Font.Size := Size;
  Result.StyleElements := [];
  Result.Font.Color := Color;
  Result.Color := PageColor;
  Place(Result, X, Y, W, H);
end;

procedure PaintButton(Button: TBitmapButton; Text: String; Fill: TColor);
var
  Bitmap: TBitmap;
begin
  Button.Caption := Text;
  StringChangeEx(Text, '&', '', True);
  Bitmap := TBitmap.Create;
  try
    Bitmap.Width := Button.Width - 4;
    Bitmap.Height := Button.Height - 4;
    with Bitmap.Canvas do
    begin
      Brush.Color := PageColor;
      Pen.Color := PageColor;
      Rectangle(0, 0, Bitmap.Width, Bitmap.Height);
      Brush.Color := Fill;
      Pen.Color := Fill;
      RoundRect(0, 0, Bitmap.Width, Bitmap.Height, ScaleX(14), ScaleY(14));
      Font.Name := 'Segoe UI';
      Font.Size := 10;
      Font.Style := [fsBold];
      Font.Color := clWhite;
      TextOut((Bitmap.Width - TextWidth(Text)) div 2,
        (Bitmap.Height - TextHeight(Text)) div 2, Text);
    end;
    Button.Bitmap := Bitmap;
  finally
    Bitmap.Free;
  end;
end;

function ButtonAt(Parent: TWinControl; Text: String; X, Y, W, H: Integer; Fill: TColor; Click: TNotifyEvent): TBitmapButton;
begin
  Result := TBitmapButton.Create(WizardForm);
  Result.Parent := Parent;
  Result.BackColor := PageColor;
  Result.TabStop := True;
  Result.OnClick := Click;
  Place(Result, X, Y, W, H);
  PaintButton(Result, Text, Fill);
end;

procedure PaintProgress(Percent: Integer);
var
  Bitmap: TBitmap;
begin
  if Percent = ProgressPercent then Exit;
  ProgressPercent := Percent;
  ProgressValue.Caption := IntToStr(Percent) + '%';
  Bitmap := TBitmap.Create;
  try
    Bitmap.Width := ProgressTrack.Width;
    Bitmap.Height := ProgressTrack.Height;
    with Bitmap.Canvas do
    begin
      Brush.Color := PageColor;
      Pen.Color := PageColor;
      Rectangle(0, 0, Bitmap.Width, Bitmap.Height);
      Brush.Color := ControlColor;
      Pen.Color := ControlColor;
      RoundRect(0, 0, Bitmap.Width, Bitmap.Height, ScaleX(8), ScaleY(8));
      if Percent > 0 then
      begin
        Brush.Color := AccentColor;
        Pen.Color := AccentColor;
        RoundRect(0, 0, Bitmap.Width * Percent div 100, Bitmap.Height, ScaleX(8), ScaleY(8));
      end;
    end;
    ProgressTrack.Bitmap := Bitmap;
  finally
    Bitmap.Free;
  end;
end;

function BorderlessProc(Window: HWND; Message: Cardinal; WParam, LParam, Id, Data: LongInt): LongInt;
var
  Point: TPoint;
begin
  Result := DefSubclassProc(Window, Message, WParam, LParam);
  if Message = $0084 then
  begin
    if Window <> InstallerWindow then Result := -1
    else if GetCursorPos(Point) and ScreenToClient(Window, Point) then
      if (Point.Y >= 0) and (Point.Y < ScaleY(82)) and (Point.X < ScaleX(430)) then
        Result := 2;
  end;
end;

procedure PrimaryClick(Sender: TObject);
begin
  if WizardForm.NextButton.Enabled then
    WizardForm.NextButton.OnClick(WizardForm.NextButton);
end;

procedure CancelClick(Sender: TObject);
begin
  if WizardForm.CancelButton.Enabled then
    WizardForm.CancelButton.OnClick(WizardForm.CancelButton);
end;

procedure BrowseClick(Sender: TObject);
begin
  WizardForm.DirBrowseButton.OnClick(WizardForm.DirBrowseButton);
end;

procedure CloseWithoutLaunch(Sender: TObject);
var
  I: Integer;
begin
  for I := 0 to WizardForm.RunList.Items.Count - 1 do
    WizardForm.RunList.Checked[I] := False;
  PrimaryClick(Sender);
end;

procedure ExitClick(Sender: TObject);
begin
  if WizardForm.CurPageID = wpFinished then CloseWithoutLaunch(Sender)
  else CancelClick(Sender);
end;

procedure InitializeWizard;
var
  I: Integer;
  Tasks: String;
  Brand, Subtitle: TNewStaticText;
  BrandIcon: TBitmapImage;
  InputSurface: TBitmapImage;
  InputBitmap: TBitmap;
  Region: THandle;
begin
  CustomWizard := not WizardSilent and not HighContrastActive;
  if not CustomWizard then
    Exit;
  WizardForm.BorderStyle := bsNone;
  WizardForm.ClientWidth := ScaleX(500);
  WizardForm.ClientHeight := ScaleY(420);
  WizardForm.MainPanel.Visible := False;
  WizardForm.Bevel.Visible := False;
  WizardForm.Bevel1.Visible := False;
  WizardForm.BackButton.Visible := False;
  InstallerWindow := WizardForm.Handle;
  WindowCallback := CreateCallback(@BorderlessProc);
  SetWindowSubclass(InstallerWindow, WindowCallback, 1, 0);
  Region := CreateRoundRectRgn(0, 0, WizardForm.Width, WizardForm.Height, ScaleX(24), ScaleY(24));
  if SetWindowRgn(WizardForm.Handle, Region, True) = 0 then DeleteObject(Region);
  Place(WizardForm.OuterNotebook, 28, 118, 444, 214);
  WizardForm.InnerNotebook.Align := alClient;
  BrandIcon := TBitmapImage.Create(WizardForm);
  BrandIcon.Parent := WizardForm;
  Place(BrandIcon, 28, 26, 32, 32);
  ExtractTemporaryFile('kitsura.ico');
  InitializeBitmapImageFromIcon(BrandIcon, ExpandConstant('{tmp}\kitsura.ico'), PageColor, [32, 48, 64]);
  Brand := LabelAt(WizardForm, '{{DISPLAY_NAME}}', 68, 24, 390, 26, 12, clWhite);
  Brand.Font.Style := [fsBold];
  HeaderWindows[0] := Brand.Handle;
  SetWindowSubclass(Brand.Handle, WindowCallback, 1, 0);
  Subtitle := LabelAt(WizardForm, CustomMessage('SetupSubtitle') + '  /  {{APP_VERSION}}',
    68, 53, 390, 22, 9, $A59A8D);
  HeaderWindows[1] := Subtitle.Handle;
  SetWindowSubclass(Subtitle.Handle, WindowCallback, 1, 0);
  ExitAction := ButtonAt(WizardForm, '×', 438, 22, 36, 36, PageColor, @ExitClick);
  ExitAction.Caption := CustomMessage('CloseSetup');
  for I := 0 to 2 do
    StepDots[I] := LabelAt(WizardForm, '●', 28 + I * 16, 86, 12, 16, 8, $40332A);
  WizardForm.SelectDirBitmapImage.Visible := False;
  WizardForm.SelectDirBrowseLabel.Visible := False;
  WizardForm.DiskSpaceLabel.Visible := False;
  WizardForm.SelectDirLabel.Caption := CustomMessage('InstallFolder');
  WizardForm.SelectDirLabel.FocusControl := WizardForm.DirEdit;
  WizardForm.SelectDirLabel.Font.Style := [fsBold];
  Place(WizardForm.SelectDirLabel, 0, 0, 444, 30);
  InputSurface := TBitmapImage.Create(WizardForm);
  InputSurface.Parent := WizardForm.SelectDirPage;
  Place(InputSurface, 0, 44, 336, 44);
  InputBitmap := TBitmap.Create;
  try
    InputBitmap.Width := InputSurface.Width;
    InputBitmap.Height := InputSurface.Height;
    with InputBitmap.Canvas do
    begin
      Brush.Color := PageColor;
      Pen.Color := PageColor;
      Rectangle(0, 0, InputBitmap.Width, InputBitmap.Height);
      Brush.Color := ControlColor;
      Pen.Color := ControlColor;
      RoundRect(0, 0, InputBitmap.Width, InputBitmap.Height, ScaleX(14), ScaleY(14));
    end;
    InputSurface.Bitmap := InputBitmap;
  finally
    InputBitmap.Free;
  end;
  WizardForm.DirEdit.StyleElements := [];
  WizardForm.DirEdit.BorderStyle := bsNone;
  WizardForm.DirEdit.Color := ControlColor;
  WizardForm.DirEdit.Font.Color := clWhite;
  Place(WizardForm.DirEdit, 12, 57, 312, 22);
  WizardForm.DirEdit.BringToFront;
  WizardForm.DirBrowseButton.Visible := False;
  BrowseAction := ButtonAt(WizardForm.SelectDirPage, WizardForm.DirBrowseButton.Caption,
    344, 44, 102, 44, ControlColor, @BrowseClick);
  DesktopShortcut := TNewCheckBox.Create(WizardForm);
  DesktopShortcut.Parent := WizardForm.SelectDirPage;
  DesktopShortcut.Caption := CustomMessage('CreateDesktopIcon');
  DesktopShortcut.Checked := FileExists(ExpandConstant('{autodesktop}\{{DISPLAY_NAME}}.lnk'));
  Tasks := Lowercase(ExpandConstant('{param:tasks|__unspecified__}'));
  if Tasks <> '__unspecified__' then
    DesktopShortcut.Checked := Pos(',desktopicon,', ',' + Tasks + ',') > 0;
  Tasks := ',' + Lowercase(ExpandConstant('{param:mergetasks|}')) + ',';
  if Pos(',desktopicon,', Tasks) > 0 then DesktopShortcut.Checked := True;
  if Pos(',!desktopicon,', Tasks) > 0 then DesktopShortcut.Checked := False;
  Place(DesktopShortcut, 0, 112, 444, 32);
  Place(WizardForm.StatusLabel, 0, 8, 444, 40);
  WizardForm.ProgressGauge.Visible := False;
  ProgressTrack := TBitmapImage.Create(WizardForm);
  ProgressTrack.Parent := WizardForm.InstallingPage;
  Place(ProgressTrack, 0, 66, 444, 8);
  Place(WizardForm.FilenameLabel, 0, 94, 444, 62);
  ProgressValue := LabelAt(WizardForm.InstallingPage, '', 0, 164, 444, 26, 11, AccentColor);
  ProgressPercent := -1;
  PaintProgress(0);
  WizardForm.WizardBitmapImage2.Visible := False;
  FinishedSymbol := LabelAt(WizardForm.FinishedPage, '✓', 0, 0, 44, 44, 26, AccentColor);
  Place(WizardForm.FinishedHeadingLabel, 0, 56, 444, 42);
  Place(WizardForm.FinishedLabel, 0, 110, 444, 44);
  Place(WizardForm.YesRadio, 0, 154, 444, 24);
  Place(WizardForm.NoRadio, 0, 182, 444, 24);
  Place(WizardForm.CancelButton, -1000, -1000, 96, 38);
  WizardForm.CancelButton.TabStop := False;
  Place(WizardForm.NextButton, 312, 354, 160, 38);
  CancelAction := ButtonAt(WizardForm, SetupMessage(msgButtonCancel),
    26, 352, 102, 42, ControlColor, @CancelClick);
  PrimaryButton := ButtonAt(WizardForm, '', 312, 352, 160, 42, AccentColor, @PrimaryClick);
  PrimaryButton.Visible := False;
  CloseButton := ButtonAt(WizardForm, CustomMessage('CloseSetup'),
    200, 352, 100, 42, ControlColor, @CloseWithoutLaunch);
  CloseButton.Visible := False;
end;

function ShouldSkipPage(PageID: Integer): Boolean;
begin
  Result := CustomWizard and (PageID = wpSelectTasks);
  if Result then
    if DesktopShortcut.Checked then WizardSelectTasks('desktopicon')
    else WizardSelectTasks('!desktopicon');
end;

procedure CurPageChanged(PageID: Integer);
var
  I, Step: Integer;
  Caption: String;
begin
  if not CustomWizard then
    Exit;
  if PageID = wpWelcome then
    Exit;
  Step := 0;
  if PageID >= wpPreparing then Step := 1;
  if PageID = wpFinished then Step := 2;
  for I := 0 to 2 do
    if I <= Step then StepDots[I].Font.Color := AccentColor
    else StepDots[I].Font.Color := $40332A;
  PrimaryButton.Visible := (PageID = wpSelectDir) or (PageID = wpFinished);
  PrimaryButton.Enabled := WizardForm.NextButton.Enabled;
  Caption := WizardForm.NextButton.Caption;
  if PrimaryButton.Visible then
    Place(WizardForm.NextButton, -1000, -1000, 160, 38)
  else Place(WizardForm.NextButton, 312, 354, 160, 38);
  WizardForm.NextButton.TabStop := not PrimaryButton.Visible;
  CancelAction.Visible := WizardForm.CancelButton.Visible;
  CancelAction.Enabled := WizardForm.CancelButton.Enabled;
  ExitAction.Enabled := WizardForm.CancelButton.Enabled or (PageID = wpFinished);
  WizardForm.BackButton.Visible := False;
  if PageID = wpSelectDir then Caption := CustomMessage('InstallAction');
  CloseButton.Visible := False;
  if PageID = wpFinished then
  begin
    FinishedSymbol.Visible := not WizardForm.YesRadio.Visible;
    WizardForm.FinishedHeadingLabel.Caption := CustomMessage('FinishedHeading');
    if not WizardForm.YesRadio.Visible then
      WizardForm.FinishedLabel.Caption := CustomMessage('FinishedBody');
    if WizardForm.RunList.Items.Count > 0 then
    begin
      WizardForm.RunList.Visible := False;
      Caption := CustomMessage('LaunchAction');
      CloseButton.Visible := True;
    end;
  end;
  if PageID = wpPreparing then
  begin
    WizardForm.PreparingErrorBitmapImage.Visible := False;
    Place(WizardForm.PreparingLabel, 0, 0, 444, 74);
    Place(WizardForm.PreparingMemo, 0, 78, 444, 74);
    Place(WizardForm.PreparingYesRadio, 0, 160, 444, 24);
    Place(WizardForm.PreparingNoRadio, 0, 188, 444, 24);
  end;
  StringChangeEx(Caption, '&', '', True);
  PaintButton(PrimaryButton, Caption, AccentColor);
end;

procedure CurInstallProgressChanged(CurProgress, MaxProgress: Integer);
begin
  if CustomWizard and (MaxProgress > 0) then
    PaintProgress(Round(CurProgress * 100.0 / MaxProgress));
end;

procedure DeinitializeSetup;
var
  I: Integer;
begin
  if CustomWizard and (WindowCallback <> 0) then
  begin
    for I := 0 to 1 do
      RemoveWindowSubclass(HeaderWindows[I], WindowCallback, 1);
    RemoveWindowSubclass(InstallerWindow, WindowCallback, 1);
  end;
end;

procedure WaitForUpdatingApp;
var
  Handle: THandle;
begin
  if not IsAppUpdate then
    Exit;
  Handle := OpenProcess(SYNCHRONIZE, False, UpdatingAppPid);
  if Handle <> 0 then
  begin
    WaitForSingleObject(Handle, 15000);
    CloseHandle(Handle);
  end;
end;

// FlClash and FlClash rs ship processes of the same names, so a name alone
// would also end the other installation's.
procedure KillProcesses;
var
  AppDir: String;
  ResultCode: Integer;
begin
  AppDir := AddBackslash(ExpandConstant('{app}'));
  StringChangeEx(AppDir, '''', '''''', True);
  Exec('powershell.exe',
    '-NoProfile -NonInteractive -Command "Get-Process -Name KitsuraConnect,FlClashCore,KitsuraConnectHelperService -ErrorAction SilentlyContinue | ' +
    'Where-Object { $_.Path -and $_.Path.StartsWith(''' + AppDir + ''', [StringComparison]::OrdinalIgnoreCase) } | Stop-Process -Force"',
    '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

function UnregisterHelperService(KeepGuard: Boolean): Boolean;
var
  HelperPath, Arguments: String;
  ResultCode: Integer;
begin
  Result := True;
  if KeepGuard then
  begin
    ExtractTemporaryFile('KitsuraConnectHelperService.exe');
    HelperPath := ExpandConstant('{tmp}\\KitsuraConnectHelperService.exe');
    Arguments := 'uninstall --keep-guard';
  end
  else
  begin
    HelperPath := ExpandConstant('{app}\\KitsuraConnectHelperService.exe');
    Arguments := 'uninstall';
  end;
  if FileExists(HelperPath) then
  begin
    Result := Exec(HelperPath, Arguments, '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
    Result := Result and (ResultCode = 0);
  end;
end;

procedure ClearStaleProxy;
var
  AppPath: String;
  ResultCode: Integer;
begin
  AppPath := ExpandConstant('{app}\\{{EXECUTABLE_NAME}}');
  if FileExists(AppPath) then
  begin
    Exec(AppPath, '--clear-stale-proxy', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  end;
end;

function PointsIntoApp(Value: String): Boolean;
begin
  Result := Pos(Lowercase(AddBackslash(ExpandConstant('{app}'))), Lowercase(Value)) > 0;
end;

// The value name is appName, which DISPLAY_NAME follows, and the schemes are
// protocolSchemes, both in lib/common.
procedure RemoveUserRegistrations;
var
  Schemes: TArrayOfString;
  Value: String;
  i: Integer;
begin
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{DISPLAY_NAME}}', Value) and PointsIntoApp(Value) then
  begin
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', '{{DISPLAY_NAME}}');
    RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run', '{{DISPLAY_NAME}}');
  end;

  Schemes := ['kitsura'];
  for i := 0 to GetArrayLength(Schemes)-1 do
  begin
    if RegQueryStringValue(HKCU, 'Software\Classes\' + Schemes[i] + '\shell\open\command', '', Value) and PointsIntoApp(Value) then
    begin
      RegDeleteKeyIncludingSubkeys(HKCU, 'Software\Classes\' + Schemes[i]);
    end;
  end;
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  WaitForUpdatingApp;
  if not UnregisterHelperService(True) then
  begin
    Result := CustomMessage('StopHelperFailed');
    Exit;
  end;
  KillProcesses;
  Result := '';
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    ClearStaleProxy;
  end;
end;

function InitializeUninstall(): Boolean;
begin
  Result := UnregisterHelperService(False);
  if not Result then
  begin
    MsgBox(CustomMessage('StopHelperFailed'), mbError, MB_OK);
    Exit;
  end;
  KillProcesses;
  ClearStaleProxy;
  Result := True;
end;

// path_provider names these folders after CompanyName and ProductName in
// windows/runner/Runner.rc.
procedure RemoveUserData;
begin
  DelTree(ExpandConstant('{userappdata}\Kitsura\KitsuraConnect'), True, True, True);
  DelTree(ExpandConstant('{localappdata}\Kitsura\KitsuraConnect'), True, True, True);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usPostUninstall then
  begin
    RemoveUserRegistrations;
    if not UninstallSilent and (MsgBox(CustomMessage('RemoveUserData'), mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES) then
    begin
      RemoveUserData;
    end;
  end;
end;

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "chineseSimplified"; MessagesFile: "{{CHINESE_SIMPLIFIED_MESSAGES}}"

[CustomMessages]
english.RemoveUserData=Also delete your profiles and settings?
english.SetupSubtitle=Setup
english.InstallFolder=Installation folder
english.InstallAction=Install
english.CloseSetup=Close
english.LaunchAction=Launch Kitsura
english.FinishedHeading=You're all set
english.FinishedBody=Kitsura Connect is installed and ready to go.
english.StopHelperFailed=Could not stop the Kitsura service safely. Restart Windows and try again.
russian.RemoveUserData=Также удалить профили и настройки?
russian.SetupSubtitle=Установка
russian.InstallFolder=Папка установки
russian.InstallAction=Установить
russian.CloseSetup=Закрыть
russian.LaunchAction=Запустить Kitsura
russian.FinishedHeading=Всё готово
russian.FinishedBody=Kitsura Connect установлен и готов к работе.
russian.StopHelperFailed=Не удалось безопасно остановить службу Kitsura. Перезагрузите Windows и повторите попытку.
chineseSimplified.RemoveUserData=同时删除配置和设置？
chineseSimplified.SetupSubtitle=安装
chineseSimplified.InstallFolder=安装文件夹
chineseSimplified.InstallAction=安装
chineseSimplified.CloseSetup=关闭
chineseSimplified.LaunchAction=启动 Kitsura
chineseSimplified.FinishedHeading=安装完成
chineseSimplified.FinishedBody=Kitsura Connect 已安装，可以开始使用。
chineseSimplified.StopHelperFailed=无法安全停止 Kitsura 服务。请重启 Windows 后重试。

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; Flags: unchecked
[Files]
Source: "{{SETUP_ICON_FILE}}"; DestName: "kitsura.ico"; Flags: dontcopy
Source: "{{SOURCE_DIR}}\\KitsuraConnectHelperService.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{{SOURCE_DIR}}\\*"; DestDir: "{app}"; Excludes: "KitsuraConnectHelperService.exe"; Flags: ignoreversion recursesubdirs createallsubdirs
; NOTE: Don't use "Flags: ignoreversion" on any shared system files

[Icons]
Name: "{autoprograms}\\{{DISPLAY_NAME}}"; Filename: "{app}\\{{EXECUTABLE_NAME}}"
Name: "{autodesktop}\\{{DISPLAY_NAME}}"; Filename: "{app}\\{{EXECUTABLE_NAME}}"; Tasks: desktopicon
[Run]
Filename: "{app}\\{{EXECUTABLE_NAME}}"; Description: "{cm:LaunchProgram,{{DISPLAY_NAME}}}"; Flags: runascurrentuser nowait postinstall skipifsilent; Check: not IsAppUpdate
Filename: "{app}\\{{EXECUTABLE_NAME}}"; Flags: runascurrentuser nowait; Check: IsAppUpdate
