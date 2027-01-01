<#
.SYNOPSIS
    Folder Size Viewer - See what's taking up space on each drive and the NAS, as a map you can click into.

.DESCRIPTION
    PowerShell/WPF tool for seeing what takes up space on each drive.

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Folder Size Viewer v<version>\" release folders, their zips and
                                        "Folder Size Viewer.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Folder Size Viewer

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

# -Path <folder> opens the app straight on that folder and scans it
# (After Hours' "Clips folder sizes" tile uses it).
param([string]$Path)

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Folder Size Viewer v<version>".
$script:AppName     = 'Folder Size Viewer'
$script:AppVersion  = '1.07'
$script:Description = 'PowerShell/WPF tool for seeing what takes up space on each drive'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Folder-Size-Viewer'
$script:IsPrivate   = $false  # public tool: settings and data in %APPDATA%\<App Name>
$script:AppId       = 'jason4bury.Folder-Size-Viewer'   # taskbar ID; the shortcut made by New-FolderSizeViewerShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Folder Size Viewer v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"") +
        $(if ($Path) { @('-Path', "`"$Path`"") } else { @() })
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
$script:AssetsDir  = @((Join-Path $script:ProgramDir 'assets'), (Join-Path (Split-Path -Parent $script:ProgramDir) 'assets')) |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
if (-not $script:AssetsDir) { $script:AssetsDir = Join-Path $script:ProgramDir 'assets' }

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Private tools: <project>\Data, beside Source\ and
       Builds\, so nothing is written to the unencrypted drive. Never inside Source\ (keeps
       personal data out of git) or a release folder (each version has its own, so data kept
       there would be left behind by the next version). #>
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    # Source\src\<script> or Builds\<App> v<x.yy>\<script>: <project> is two levels up.
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')   # an unpacked release zip somewhere else
}
$script:StartPath    = if ($Path) { $Path.Trim().Trim('"') } else { '' }
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms

# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}


# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen BitmapImage for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption  = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}


function Get-AppSetting {
    <# Settings from settings.json in the data folder: the look and the last drive or folder scanned. #>
    $s = @{ Look = 'Light'; LastPath = '' }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { $s[$p.Name] = [string]$p.Value }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { [pscustomobject]$script:Settings | ConvertTo-Json | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows). Used from the next start.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'System' {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no Windows look setting saved: use the light look
        }
        default { return $false }
    }
}
$script:Dark = Test-DarkLook
$script:Palette = if ($script:Dark) {
    @{ Page = '#16191E'; Card = '#1F242B'; Line = '#343B45'; ScrollThumb = '#343B45'; Ink = '#E6E9EE'; Soft = '#9AA3AE'; Accent = '#4C9BE8'; AccentInk = '#FFFFFF'
       Field = '#14171B'; UpdateBack = '#3A3022'; Hover = '#2A313A'; Select = '#24425F'; Good = '#4CC38A'; Warn = '#E0A040'; Bad = '#F07178'; Changed = '#2B3A2E' }
} else {
    @{ Page = '#F3F5F8'; Card = '#FFFFFF'; Line = '#D7DCE3'; ScrollThumb = '#848C97'; Ink = '#1E2530'; Soft = '#5E6875'; Accent = '#1F6FBF'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; UpdateBack = '#FFF4E0'; Hover = '#EAF0F7'; Select = '#D6E6F7'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Changed = '#E7F5EC' }
}
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('FsvDwm' -as [type])) { Add-Type -Namespace '' -Name 'FsvDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][FsvDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...). #>
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}

# Shared styles: rounded buttons (normal and accent), text boxes and the list.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Accent}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Accent}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <!-- Slim rounded scroll bars: a thin handle on a clear track, no arrow buttons. It widens a
         little while the pointer is over it and darkens on hover and drag. -->
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="6,4"/><Setter Property="VerticalContentAlignment" Value="Center"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="460" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="20"/>
    <TextBox x:Name="MsgInput" Margin="0,12,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="80" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="80" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-AppMessage {
    <# A message, a question (with -NoText: $true for the first button) or, with -Ask,
       a question with a text box (returns the text, or $null when cancelled). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [switch]$Ask, [string]$Default = '', [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo'); $box = $w.FindName('MsgInput')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    if ($Ask) { $box.Visibility = 'Visible'; $box.Text = $Default; $w.Add_ContentRendered({ $box.Focus(); $box.SelectAll() }) }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; $w.Close() })
    $no.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
    if ($Ask) { if ($script:MsgAnswer) { return $box.Text.Trim() } else { return $null } }
    return $script:MsgAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="440">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Folder-Size-Viewer.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Settings and data: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

#region SCAN
# ---------------------------------------------------------------------------
#  The scan (C#, on a background thread, so the window stays usable) and the
#  map layout. Folder links and junctions are not followed, so nothing is counted twice.
# ---------------------------------------------------------------------------
if (-not ('FsNode' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;

public class FsNode {
    public string Name;
    public string Path;
    public long Size;
    public long Files;
    public bool IsFiles;          // the "files in this folder" block
    public bool Denied;           // couldn't be read
    public FsNode Parent;
    public List<FsNode> Kids = new List<FsNode>();
}

public static class FsScan {
    public static volatile bool Cancel;
    public static volatile bool Busy;
    public static long Folders;
    public static long Errors;
    public static string Now = "";
    public static FsNode Result;
    public static string Failure;
    public static List<string> Unreadable = new List<string>();   // the first few folders that couldn't be read

    public static void Start(string root) {
        Cancel = false; Busy = true; Folders = 0; Errors = 0; Result = null; Failure = null; Now = root; Unreadable = new List<string>();
        Task.Run(() => {
            try {
                var n = new FsNode { Name = root, Path = root };
                Walk(n);
                Result = n;
            } catch (Exception e) { Failure = e.Message; }
            finally { Busy = false; }
        });
    }

    static void Note(string path) { lock (Unreadable) { if (Unreadable.Count < 20) Unreadable.Add(path); } }

    static void Walk(FsNode n) {
        if (Cancel) return;
        Now = n.Path;
        System.Threading.Interlocked.Increment(ref Folders);
        var d = new DirectoryInfo(n.Path);
        long here = 0, count = 0;
        try {
            foreach (var f in d.EnumerateFiles()) { here += f.Length; count++; }
        } catch (Exception) { n.Denied = true; System.Threading.Interlocked.Increment(ref Errors); Note(n.Path); }
        if (count > 0) n.Kids.Add(new FsNode { Name = "Files in this folder", Path = n.Path, Size = here, Files = count, IsFiles = true, Parent = n });
        n.Files += count;
        IEnumerable<DirectoryInfo> subs;
        try { subs = new List<DirectoryInfo>(d.EnumerateDirectories()); }
        catch (Exception) { if (!n.Denied) { n.Denied = true; System.Threading.Interlocked.Increment(ref Errors); Note(n.Path); } subs = new DirectoryInfo[0]; }
        foreach (var s in subs) {
            if (Cancel) return;
            if ((s.Attributes & FileAttributes.ReparsePoint) != 0) continue;   // junctions and links
            var k = new FsNode { Name = s.Name, Path = s.FullName, Parent = n };
            Walk(k);
            n.Kids.Add(k);
            n.Size += k.Size; n.Files += k.Files;
        }
        n.Size += here;
        n.Kids.Sort((a, b) => b.Size.CompareTo(a.Size));
    }
}

// Squarified treemap: rectangles that stay as close to square as they can, biggest first.
public static class FsMap {
    public static List<double[]> Layout(double[] sizes, double x, double y, double w, double h) {
        var rects = new List<double[]>();
        double total = 0; foreach (var s in sizes) total += s;
        if (total <= 0 || w <= 0 || h <= 0) return rects;
        var area = new double[sizes.Length];
        for (int i = 0; i < sizes.Length; i++) area[i] = sizes[i] / total * w * h;
        int start = 0;
        while (start < area.Length) {
            double side = Math.Min(w, h);
            int end = start; double sum = 0, worst = double.MaxValue;
            while (end < area.Length) {
                double s2 = sum + area[end];
                double mx = 0, mn = double.MaxValue;
                for (int i = start; i <= end; i++) { mx = Math.Max(mx, area[i]); mn = Math.Min(mn, area[i]); }
                double ratio = Math.Max(side * side * mx / (s2 * s2), (s2 * s2) / (side * side * mn));
                if (ratio > worst) break;
                worst = ratio; sum = s2; end++;
            }
            double thick = sum / side, pos = 0;
            for (int i = start; i < end; i++) {
                double len = area[i] / thick;
                if (w >= h) rects.Add(new[] { x, y + pos, thick, len }); else rects.Add(new[] { x + pos, y, len, thick });
                pos += len;
            }
            if (w >= h) { x += thick; w -= thick; } else { y += thick; h -= thick; }
            start = end;
        }
        return rects;
    }
}
'@
}
#endregion SCAN

function Format-Size([double]$Bytes) {
    if ($Bytes -ge 1TB) { return '{0:N2} TB' -f ($Bytes / 1TB) }
    if ($Bytes -ge 1GB) { return '{0:N1} GB' -f ($Bytes / 1GB) }
    if ($Bytes -ge 1MB) { return '{0:N0} MB' -f ($Bytes / 1MB) }
    if ($Bytes -ge 1KB) { return '{0:N0} KB' -f ($Bytes / 1KB) }
    return "$([int64]$Bytes) bytes"
}

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Folder Size Viewer shows what is taking up space on a drive, the NAS or any folder, as a map: each block is a folder, and the bigger the block, the more space it takes.
## Scanning
- Pick a drive in the list (your drives and mapped NAS shares, with their free space), or Choose folder... for any folder, then press Scan.
- A big drive takes a minute or two (the NAS longer); the status bar counts the folders as it goes, and Stop ends the scan early.
Nothing is changed: it only reads sizes.

=== The map and list
## The map
- Click a block to go into that folder, and Up (or Backspace) to come back.
- Hover over a block to see its size and how many files it holds.
- "Files in this folder" is the loose files that sit directly in the folder. Small folders are put together as "Other".
## The list
On the right are the same folders, biggest first, with their size and share of the folder you are in.
- Double-click one to go into it.
- Open in Explorer opens the folder you are in.
## Folders it can't read
A few folders can't be read: some need administrator rights (start the app with Run as admin to include them), and Windows keeps some private even from administrators, such as System Volume Information on each drive. They are left out; the status bar names them, and clicking it shows the full list.
Folder links (junctions) are not followed, so nothing is counted twice.

=== More
## Look
The Look button switches between Light, Dark and the same as Windows, from the next start.
## Opening Help
Press F1 (or the Help button) to open this Help.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1230" Height="760" MinWidth="760" MinHeight="460" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="13" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <!-- Drive list in the app's own look (light and dark): a rounded box with a chevron, and a matching drop-down. -->
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,12,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="MinWidth" Value="360"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="12,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="360" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,6" CornerRadius="6"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ProgressBar"><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Background" Value="{Line}"/><Setter Property="BorderThickness" Value="0"/></Style>
  </Window.Resources>
  <DockPanel>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,12" MinHeight="72">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnExplorer" Content="Open in Explorer" IsEnabled="False"/>
          <Button x:Name="BtnLook"/>
          <Button x:Name="BtnHelp" Content="Help" ToolTip="Help (F1)"/>
          <Button x:Name="BtnAbout" Content="About" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" HorizontalAlignment="Left" TextAlignment="Left" TextWrapping="Wrap" LineHeight="20" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <ProgressBar x:Name="Progress" DockPanel.Dock="Bottom" Height="3" IsIndeterminate="True" Visibility="Hidden"/>
    <DockPanel DockPanel.Dock="Top" Margin="18,14,18,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnFolder" Content="Choose folder..."/>
        <Button x:Name="BtnScan" Content="Scan" Style="{StaticResource Accent}" MinWidth="90" Margin="0"/>
      </StackPanel>
      <ComboBox x:Name="CmbDrive" HorizontalAlignment="Left" VerticalContentAlignment="Center" Height="34"/>
    </DockPanel>
    <DockPanel DockPanel.Dock="Top" Margin="18,12,18,0">
      <Button x:Name="BtnUp" DockPanel.Dock="Left" Content="Up" IsEnabled="False" ToolTip="Back to the folder above (Backspace)"/>
      <TextBlock x:Name="TxtSize" DockPanel.Dock="Right" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Center"/>
      <TextBlock x:Name="TxtPath" FontSize="16" FontWeight="SemiBold" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Margin="4,0,12,0"/>
    </DockPanel>
    <Grid Margin="18,12,18,12">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="340"/></Grid.ColumnDefinitions>
      <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" Padding="6" ClipToBounds="True">
        <Grid>
          <TextBlock x:Name="TxtEmpty" Foreground="{Soft}" FontSize="14" TextWrapping="Wrap" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="30"
                     Text="Pick a drive or folder above and press Scan."/>
          <Canvas x:Name="Map" ClipToBounds="True"/>
        </Grid>
      </Border>
      <Border Grid.Column="1" Margin="12,0,0,0" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" Padding="6">
        <ListBox x:Name="List" BorderThickness="0" Background="Transparent" Foreground="{Ink}" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@.Replace('STYLES', $script:Styles)

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $script:UI.TxtStatus.Text = $Text
    $script:UI.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch { Write-AppLog "Error: $($_.Exception.Message)"; [void](Show-AppMessage "Something went wrong:`n$($_.Exception.Message)`n`nDetails are in $script:LogPath") }
}

# Block colours: soft hues in the light look, deeper ones in the dark look.
$script:Hues = @(210, 150, 30, 280, 0, 180, 50, 330, 100, 240)
function Get-BlockBrush([int]$Index, [bool]$Files, [double]$Shift = 0) {
    if ($Files) { return Get-Brush 'Line' }
    $h = $script:Hues[$Index % $script:Hues.Count] / 360.0
    $s = if ($script:Dark) { 0.38 } else { 0.55 }
    $l = $(if ($script:Dark) { 0.34 } else { 0.78 }) + $Shift
    # HSL to RGB
    $q = if ($l -lt 0.5) { $l * (1 + $s) } else { $l + $s - $l * $s }
    $p = 2 * $l - $q
    $rgb = foreach ($t in @(($h + 1 / 3), $h, ($h - 1 / 3))) {
        if ($t -lt 0) { $t += 1 }; if ($t -gt 1) { $t -= 1 }
        $v = if ($t -lt 1 / 6) { $p + ($q - $p) * 6 * $t } elseif ($t -lt 1 / 2) { $q } elseif ($t -lt 2 / 3) { $p + ($q - $p) * (2 / 3 - $t) * 6 } else { $p }
        [byte][Math]::Round($v * 255)
    }
    $b = New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromRgb($rgb[0], $rgb[1], $rgb[2]))
    $b.Freeze()
    return $b
}

# ---------------------------------------------------------------------------
#  Drives
# ---------------------------------------------------------------------------
function Update-Drives {
    $cmb = $script:UI.CmbDrive
    $cmb.Items.Clear()
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        if ($d.DriveType -notin 'Fixed', 'Network', 'Removable') { continue }
        $label = $d.Name.TrimEnd('\')
        try {
            if (-not $d.IsReady) { continue }
            $vol = if ($d.VolumeLabel) { "  $($d.VolumeLabel)" } else { '' }
            $kind = if ($d.DriveType -eq 'Network') { '  (NAS)' } else { '' }
            $label = "$label$vol$kind  ·  $(Format-Size $d.AvailableFreeSpace) free of $(Format-Size $d.TotalSize)"
        } catch { Write-AppLog "Couldn't read drive $($label): $($_.Exception.Message)"; continue }
        $item = New-Object Windows.Controls.ComboBoxItem
        $item.Content = $label; $item.Tag = $d.RootDirectory.FullName
        [void]$cmb.Items.Add($item)
    }
    if ($script:Settings.LastPath -and -not (@($cmb.Items | Where-Object { $_.Tag -eq $script:Settings.LastPath }).Count) -and (Test-Path -LiteralPath $script:Settings.LastPath)) {
        $item = New-Object Windows.Controls.ComboBoxItem
        $item.Content = $script:Settings.LastPath; $item.Tag = $script:Settings.LastPath
        [void]$cmb.Items.Add($item)
    }
    $pick = @($cmb.Items | Where-Object { $_.Tag -eq $script:Settings.LastPath }) | Select-Object -First 1
    $cmb.SelectedItem = if ($pick) { $pick } else { $cmb.Items[0] }
}

# ---------------------------------------------------------------------------
#  Showing a folder
# ---------------------------------------------------------------------------
$script:Current = $null
$script:MaxBlocks = 60

function Get-Blocks($Node) {
    <# The folder's children for the map: the biggest ones, then the rest as "Other". #>
    $kids = @($Node.Kids | Where-Object { $_.Size -gt 0 })
    if ($kids.Count -le $script:MaxBlocks) { return , $kids }
    $keep = @($kids[0..($script:MaxBlocks - 2)])
    $rest = @($kids[($script:MaxBlocks - 1)..($kids.Count - 1)])
    $other = New-Object FsNode
    $other.Name = "Other ($($rest.Count) smaller folders)"; $other.Path = $Node.Path; $other.IsFiles = $true
    foreach ($r in $rest) { $other.Size += $r.Size; $other.Files += $r.Files }
    return , ($keep + $other)
}

function Show-Node($Node) {
    $script:Current = $Node
    $ui = $script:UI
    $ui.TxtPath.Text = $Node.Path
    $ui.TxtSize.Text = "$(Format-Size $Node.Size)  ·  $('{0:N0}' -f $Node.Files) files"
    $ui.BtnUp.IsEnabled = [bool]$Node.Parent
    $ui.BtnExplorer.IsEnabled = $true
    $ui.TxtEmpty.Visibility = if ($Node.Size -gt 0) { 'Collapsed' } else { 'Visible' }
    if ($Node.Size -le 0) { $ui.TxtEmpty.Text = 'This folder is empty.' }

    # The list on the right
    $ui.List.Items.Clear()
    $i = 0
    foreach ($k in @($Node.Kids | Where-Object { $_.Size -gt 0 })) {
        $pct = if ($Node.Size) { $k.Size / $Node.Size } else { 0 }
        $row = New-Object Windows.Controls.StackPanel
        $top = New-Object Windows.Controls.DockPanel
        $sz = New-Object Windows.Controls.TextBlock; $sz.Text = "$(Format-Size $k.Size)   $('{0:P0}' -f $pct)"; $sz.Foreground = Get-Brush 'Soft'
        [Windows.Controls.DockPanel]::SetDock($sz, 'Right'); [void]$top.Children.Add($sz)
        $nm = New-Object Windows.Controls.TextBlock; $nm.Text = $k.Name; $nm.TextTrimming = 'CharacterEllipsis'; $nm.Margin = '0,0,8,0'
        if (-not $k.IsFiles) { $nm.FontWeight = 'SemiBold' } else { $nm.FontStyle = 'Italic' }
        [void]$top.Children.Add($nm)
        [void]$row.Children.Add($top)
        $bar = New-Object Windows.Controls.Border; $bar.Height = 4; $bar.CornerRadius = 2; $bar.Margin = '0,5,0,0'; $bar.HorizontalAlignment = 'Left'
        $bar.Width = [Math]::Max(2, 290 * $pct); $bar.Background = Get-BlockBrush $i $k.IsFiles
        [void]$row.Children.Add($bar)
        $item = New-Object Windows.Controls.ListBoxItem; $item.Content = $row; $item.Tag = $k
        $item.ToolTip = if ($k.IsFiles) { "$($k.Name): $('{0:N0}' -f $k.Files) files" } else { "$($k.Path)`n$('{0:N0}' -f $k.Files) files$(if ($k.Denied) { "`nSome of it couldn't be read" })" }
        [void]$ui.List.Items.Add($item)
        $i++
    }
    Update-Map
}

function Update-Map {
    $ui = $script:UI
    $canvas = $ui.Map
    $canvas.Children.Clear()
    $node = $script:Current
    if (-not $node -or $node.Size -le 0) { return }
    $w = $canvas.ActualWidth; $h = $canvas.ActualHeight
    if ($w -lt 20 -or $h -lt 20) { return }
    $blocks = Get-Blocks $node
    if (-not $blocks.Count) { return }
    $rects = [FsMap]::Layout([double[]]@($blocks | ForEach-Object { [double]$_.Size }), 0, 0, $w, $h)
    $ink = Get-Brush 'Ink'
    for ($i = 0; $i -lt $rects.Count; $i++) {
        $r = $rects[$i]; $b = $blocks[$i]
        Add-Block $canvas $b $r[0] $r[1] $r[2] $r[3] (Get-BlockBrush $i $b.IsFiles) $ink $true
        # Big folders also show what is inside them: their own folders as smaller blocks under a title strip.
        if (-not $b.IsFiles -and $b.Kids.Count -gt 1 -and $r[2] -gt 140 -and $r[3] -gt 110) {
            $inner = @($b.Kids | Where-Object { $_.Size -gt 0 } | Select-Object -First 24)
            $ir = [FsMap]::Layout([double[]]@($inner | ForEach-Object { [double]$_.Size }), $r[0] + 5, $r[1] + 26, $r[2] - 10, $r[3] - 31)
            for ($j = 0; $j -lt $ir.Count; $j++) {
                $shade = if ($script:Dark) { -0.06 - 0.03 * ($j % 3) } else { -0.07 - 0.04 * ($j % 3) }
                Add-Block $canvas $inner[$j] $ir[$j][0] $ir[$j][1] $ir[$j][2] $ir[$j][3] (Get-BlockBrush $i $inner[$j].IsFiles $shade) $ink $false
            }
        }
    }
}

function Add-Block($Canvas, $Node, [double]$X, [double]$Y, [double]$W, [double]$H, $Fill, $Ink, [bool]$Outer) {
    <# One block on the map: click it to go into that folder. #>
    $box = New-Object Windows.Controls.Border
    $box.Width = [Math]::Max(0, $W - 2); $box.Height = [Math]::Max(0, $H - 2)
    [Windows.Controls.Canvas]::SetLeft($box, $X + 1); [Windows.Controls.Canvas]::SetTop($box, $Y + 1)
    $box.Background = $Fill
    $box.CornerRadius = if ($Outer) { 6 } else { 3 }
    $box.Tag = $Node
    $where = if ($Node.Parent -and $Node.Parent -ne $script:Current) { "`nin $($Node.Parent.Name)" } else { '' }
    $box.ToolTip = "$($Node.Name)$where`n$(Format-Size $Node.Size)  ·  $('{0:N0}' -f $Node.Files) files" + $(if (-not $Node.IsFiles -and $Node.Kids.Count) { "`nClick to go in" } else { '' })
    if (-not $Node.IsFiles -and $Node.Kids.Count) {
        $box.Cursor = [Windows.Input.Cursors]::Hand
        $box.Add_MouseLeftButtonUp({ param($s, $e) Show-Node $s.Tag; $e.Handled = $true })
        $box.Add_MouseEnter({ $this.Opacity = 0.85 })
        $box.Add_MouseLeave({ $this.Opacity = 1 })
    }
    $minW = if ($Outer) { 60 } else { 70 }
    if ($box.Width -gt $minW -and $box.Height -gt 22) {
        $panel = New-Object Windows.Controls.StackPanel
        $panel.Orientation = 'Horizontal'
        $t = New-Object Windows.Controls.TextBlock
        $t.Text = $Node.Name; $t.Margin = if ($Outer) { '8,4,6,0' } else { '6,3,4,0' }
        $t.TextTrimming = 'CharacterEllipsis'; $t.Foreground = $Ink
        if ($Outer -and -not $Node.IsFiles) { $t.FontWeight = 'SemiBold' }
        if (-not $Outer) { $t.FontSize = 12 }
        $t.MaxWidth = [Math]::Max(20, $box.Width - 70)
        [void]$panel.Children.Add($t)
        $s2 = New-Object Windows.Controls.TextBlock; $s2.Text = Format-Size $Node.Size; $s2.Foreground = $Ink; $s2.Opacity = 0.7; $s2.FontSize = 12
        $s2.Margin = if ($Outer) { '0,5,6,0' } else { '0,3,4,0' }
        [void]$panel.Children.Add($s2)
        $box.Child = $panel
    }
    [void]$Canvas.Children.Add($box)
}

# ---------------------------------------------------------------------------
#  Scanning
# ---------------------------------------------------------------------------
function Start-Scan([string]$Path) {
    if ([FsScan]::Busy) { [FsScan]::Cancel = $true; Set-Status 'Stopping...'; return }
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { Set-Status "Can't find $Path" 'Warn'; return }
    $script:Settings.LastPath = $Path
    Save-AppSetting
    $script:ScanStarted = Get-Date
    [FsScan]::Start($Path)
    $script:UI.BtnScan.Content = 'Stop'
    $script:UI.Progress.Visibility = 'Visible'
    $script:UI.Map.Children.Clear(); $script:UI.List.Items.Clear()
    $script:UI.TxtEmpty.Visibility = 'Visible'; $script:UI.TxtEmpty.Text = "Reading $Path ..."
    $script:UI.TxtPath.Text = $Path; $script:UI.TxtSize.Text = ''
    Write-AppLog "Scan started: $Path"
}

function Open-StartFolder {
    <# Started with -Path: pick that folder and scan it, or say why not (a drive that isn't plugged in). #>
    if (-not $script:StartPath) { return }
    $p = $script:StartPath
    if (-not (Test-Path -LiteralPath $p -PathType Container)) {
        Set-Status "Can't find $p" 'Warn'
        [void](Show-AppMessage "Can't find $p.`n`nIf it's on a drive that isn't plugged in or switched on, connect it and try again. You can still pick another drive or folder." -Title 'Folder not found')
        return
    }
    $cmb = $script:UI.CmbDrive
    $item = @($cmb.Items | Where-Object { $_.Tag -eq $p }) | Select-Object -First 1
    if (-not $item) {
        $item = New-Object Windows.Controls.ComboBoxItem
        $item.Content = $p; $item.Tag = $p
        [void]$cmb.Items.Add($item)
    }
    $cmb.SelectedItem = $item
    Start-Scan $p
}

function Update-Scan {
    if (-not $script:ScanStarted) { return }
    $now = [string][FsScan]::Now
    if ($now.Length -gt 90) { $now = '...' + $now.Substring($now.Length - 87) }
    if ([FsScan]::Busy) { Set-Status ("Scanning: {0:N0} folders  ·  {1}" -f [FsScan]::Folders, $now); return }
    $secs = [int]((Get-Date) - $script:ScanStarted).TotalSeconds
    $script:ScanStarted = $null
    $script:UI.BtnScan.Content = 'Scan'
    $script:UI.Progress.Visibility = 'Hidden'
    if ([FsScan]::Failure) { $script:UI.TxtEmpty.Text = "Couldn't read it: $([FsScan]::Failure)"; Set-Status "Couldn't read it: $([FsScan]::Failure)" 'Bad'; Write-AppLog "Scan failed: $([FsScan]::Failure)"; return }
    $root = [FsScan]::Result
    if ([FsScan]::Cancel) { $script:UI.TxtEmpty.Text = 'Stopped. Press Scan to start again.'; Set-Status 'Stopped.'; return }
    Show-Node $root
    $err = [FsScan]::Errors
    $msg = "Read {0:N0} folders in {1} s at {2:HH:mm}." -f [FsScan]::Folders, $secs, (Get-Date)
    if ($err) {
        # Say which folders, and why: Windows keeps some (System Volume Information, other accounts'
        # folders) private even from administrators.
        $first = @([FsScan]::Unreadable)
        $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $why = if ($admin) { 'Windows keeps it private, even from administrators' } else { 'run as administrator to include it' }
        if ($err -gt 1) { $why = $why -replace '\bit\b', 'them' }
        # Friendly names: other accounts' Recycle Bins, and Windows' restore-point folder.
        $labels = @($first | ForEach-Object {
            if ($_ -match '\$RECYCLE\.BIN') { 'the Recycle Bin of other accounts' }
            elseif ($_ -match 'System Volume Information') { 'System Volume Information (restore points)' }
            elseif ($_ -match '\\WindowsApps') { 'WindowsApps (Microsoft Store apps)' }
            else { Split-Path -Leaf $_ } } | Select-Object -Unique)
        $names = ($labels | Select-Object -First 2) -join ', '
        $more = if ($labels.Count -gt 2) { ' and others' } else { '' }
        Set-Status "$msg $err folder$(if ($err -ne 1) { 's' }) left out ($why): $names$more. Click here for the list." 'Warn'
        $script:Unread = "These folders couldn't be read, so they aren't in the sizes ($why):`n`n" + ($first -join "`n") + $(if ($err -gt $first.Count) { "`n... and $($err - $first.Count) more" } else { '' })
        $script:UI.TxtStatus.ToolTip = 'Click for the full list'
        $script:UI.TxtStatus.Cursor = [Windows.Input.Cursors]::Hand
    } else { Set-Status $msg; $script:Unread = $null; $script:UI.TxtStatus.ToolTip = $null; $script:UI.TxtStatus.Cursor = $null }
    Write-AppLog "$msg Unreadable: $err $(@([FsScan]::Unreadable) -join '; ')"
}

try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"
    $icon = Get-AssetImage 'Folder-Size-Viewer.ico'
    if ($icon) { $window.Icon = $icon }
    $ui = @{}
    foreach ($n in 'BtnExplorer', 'BtnLook', 'BtnHelp', 'BtnAbout', 'TxtStatus', 'Progress', 'BtnFolder', 'BtnScan', 'CmbDrive', 'BtnUp', 'TxtSize', 'TxtPath', 'TxtEmpty', 'Map', 'List') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $setLook = { $ui.BtnLook.Content = switch ($script:Settings.Look) { 'Dark' { 'Look: Dark' } 'System' { 'Look: Auto' } default { 'Look: Light' } } }
    & $setLook
    $ui.BtnLook.ToolTip = 'Light, dark, or the same as Windows. Used the next time the app starts.'
    $ui.BtnLook.Add_Click({
        $script:Settings.Look = switch ($script:Settings.Look) { 'Light' { 'Dark' } 'Dark' { 'System' } default { 'Light' } }
        Save-AppSetting; & $setLook
        Set-Status 'Look saved. It is used the next time the app starts.'
    })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $window.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help } })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnScan.Add_Click({ Invoke-Safely { Start-Scan ([string]$ui.CmbDrive.SelectedItem.Tag) } })
    $ui.BtnFolder.Add_Click({
        Invoke-Safely {
            $dlg = New-Object HomeTools.FolderDialog
            $dlg.Description = 'Choose a folder to see what takes up its space'
            if ($dlg.ShowDialog() -eq 'OK') {
                $item = New-Object Windows.Controls.ComboBoxItem
                $item.Content = $dlg.SelectedPath; $item.Tag = $dlg.SelectedPath
                [void]$ui.CmbDrive.Items.Add($item); $ui.CmbDrive.SelectedItem = $item
                Start-Scan $dlg.SelectedPath
            }
        }
    })
    $ui.BtnUp.Add_Click({ if ($script:Current -and $script:Current.Parent) { Show-Node $script:Current.Parent } })
    $ui.BtnExplorer.Add_Click({ Invoke-Safely { if ($script:Current) { Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$($script:Current.Path)`"" } } })
    $ui.List.Add_MouseDoubleClick({
        $k = $ui.List.SelectedItem.Tag
        if ($k -and -not $k.IsFiles -and $k.Kids.Count) { Show-Node $k }
    })
    $ui.Map.Add_SizeChanged({ Update-Map })
    $ui.TxtStatus.Add_MouseLeftButtonUp({ if ($script:Unread) { [void](Show-AppMessage $script:Unread -Title 'Folders left out') } })
    $window.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -eq 'Back' -and $script:Current -and $script:Current.Parent) { Show-Node $script:Current.Parent; $e.Handled = $true }
    })
    $timer = New-Object Windows.Threading.DispatcherTimer
    $timer.Interval = [TimeSpan]::FromMilliseconds(250)
    $timer.Add_Tick({ try { Update-Scan } catch { Write-AppLog "Update: $($_.Exception.Message)" } })
    $window.Add_ContentRendered({ Invoke-Safely { Set-Status 'Looking for your drives...'; Update-Drives; Set-Status 'Pick a drive or folder and press Scan.'; $timer.Start(); Open-StartFolder } })
    $window.Add_Closing({ [FsScan]::Cancel = $true })
    $window.Add_Closed({ $timer.Stop() })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    Write-AppLog "Error: $($_.Exception.Message)"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
