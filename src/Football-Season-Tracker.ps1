<#
.SYNOPSIS
    Football Season Tracker - Keep a football team's fixtures, results, crowds and league position, season by season.

.DESCRIPTION
    PowerShell/WPF tool for tracking football fixtures, results, crowds and league positions, season by season.

    Each season has a team, its league and a list of matches: the date, kick-off, home or away,
    the opponents, the competition, the score, the crowd and the league position after the game.
    The app works out the league record (played, won, drawn, lost, goals and points), home and
    away records, form, crowds, top scorers and records, and draws the league position over the
    season. Fixture lists can be imported from a spreadsheet (CSV or Excel).

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Sourcessets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Football Season Tracker v<version>\" release folders, their zips and
                                        "Football Season Tracker.lnk", made by Build.cmd (no exe)
    Settings and data: %APPDATA%\Football Season Tracker

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Football Season Tracker v<version>".
$script:AppName     = 'Football Season Tracker'
$script:AppVersion  = '1.04'
$script:Description = 'PowerShell/WPF tool for tracking football fixtures, results, crowds and league positions, season by season'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Football-Season-Tracker'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Football-Season-Tracker'   # taskbar ID; the shortcut made by New-FootballSeasonTrackerShortcut.ps1 uses the same one

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Football Season Tracker v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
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
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own, so data kept there would be left behind by the next
       version). FST_DATA_DIR overrides it (for tests). #>
    if ($env:FST_DATA_DIR) { return $env:FST_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:SeasonsPath  = Join-Path $script:DataDir 'seasons.json'
$script:BackupsDir   = Join-Path $script:DataDir 'Backups'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
if (-not (Test-Path -LiteralPath $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.IO.Compression, System.IO.Compression.FileSystem

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look          = 'Light'    # Light, Dark or System
        NextDays      = '7'        # days ahead the next match shows in the banner
        Season        = ''         # the season last open (its Id)
        Window        = ''         # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) { if ($s.Contains($p.Name)) { $s[$p.Name] = [string]$p.Value } }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    return $s
}

function Save-AppSetting {
    try { ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8 }
    catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows), used from the next start.
#  The colour is fixed: it's chosen when the app is built, not in Settings.
#  The light and dark shades are worked out from it. (FST_PREVIEW_ACCENT is only for making colour previews.)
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
$script:AccentColour = '#1C3F94'   # Bury royal blue
if ($env:FST_PREVIEW_ACCENT -match '^#[0-9A-Fa-f]{6}$') { $script:AccentColour = $env:FST_PREVIEW_ACCENT }
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$tint = if ($script:Dark) {
    @{ Fill = $script:AccentColour; Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.55); Select = (Get-Mix $script:AccentColour '#121418' 0.45); Hover = (Get-Mix $script:AccentColour '#121418' 0.22); Band = (Get-Mix $script:AccentColour '#121418' 0.16) }
} else {
    @{ Fill = $script:AccentColour; Accent = $script:AccentColour; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.16); Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.07); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.12) }
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#121418'; Card = '#1A1D23'; Line = '#2C313A'; ScrollThumb = '#2C313A'; Ink = '#E6E9EF'; Soft = '#9AA2B1'; AccentInk = '#FFFFFF'
       Field = '#101216'; Good = '#4CC38A'; Warn = '#E8A93E'; Bad = '#F07178'; Gold = '#F2B33D' }
} else {
    @{ Page = '#F4F5F8'; Card = '#FFFFFF'; Line = '#D9DCE4'; ScrollThumb = '#858B97'; Ink = '#1B1F27'; Soft = '#5A6170'; AccentInk = '#FFFFFF'
       Field = '#FFFFFF'; Good = '#1E8A57'; Warn = '#9A5B00'; Bad = '#B3261E'; Gold = '#B7791F' }
}
foreach ($k in $tint.Keys) { $script:Palette[$k] = $tint[$k] }
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('FstDwm' -as [type])) { Add-Type -Namespace '' -Name 'FstDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][FstDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Football-Season-Tracker.ico'

# The little x inside a type-in box empties it (any TextBox using the ClearBox style).
[Windows.EventManager]::RegisterClassHandler([Windows.Controls.TextBox], [Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler]{
        param($s, $e)
        if ($e.OriginalSource -is [Windows.Controls.Button] -and $e.OriginalSource.Name -eq 'ClearX') { $s.Clear(); [void]$s.Focus(); $e.Handled = $true }
    })

# Shared styles: rounded buttons (normal and accent), slim scroll bars, text boxes (ClearBox has
# its own clear button), tick boxes, round choice buttons, drop-down lists, list rows, menus and the calendar.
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
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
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
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Icon" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="8,5"/><Setter Property="Margin" Value="0,0,4,0"/><Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="13"/>
    </Style>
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
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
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
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,4,0,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" Margin="10,0,32,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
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
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="B" Background="Transparent" Padding="12,7" CornerRadius="4"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Head" TargetType="TextBlock">
      <Setter Property="FontSize" Value="15"/><Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="Label" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{Soft}"/><Setter Property="Margin" Value="0,10,0,4"/>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <!-- The date calendar, in the app's own look (Windows' one stays light in the dark look) -->
    <Style x:Key="CalNav" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Padding="8,5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalDay" TargetType="CalendarDayButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarDayButton">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="4" Margin="1" MinWidth="32" MinHeight="30">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/><Setter TargetName="T" Property="Opacity" Value="0.55"/></Trigger>
          <Trigger Property="IsToday" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Fill}"/><Setter TargetName="T" Property="Foreground" Value="{AccentInk}"/><Setter TargetName="T" Property="Opacity" Value="1"/></Trigger>
          <Trigger Property="IsBlackedOut" Value="True"><Setter TargetName="T" Property="Opacity" Value="0.3"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalMonth" TargetType="CalendarButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarButton">
        <Border x:Name="B" Background="Transparent" CornerRadius="4" Margin="2" MinWidth="54" MinHeight="44">
          <TextBlock x:Name="T" Text="{TemplateBinding Content}" Foreground="{Ink}" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsInactive" Value="True"><Setter TargetName="T" Property="Foreground" Value="{Soft}"/></Trigger>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="HasSelectedDays" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="CalItem" TargetType="CalendarItem">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CalendarItem">
        <ControlTemplate.Resources>
          <DataTemplate x:Key="{x:Static CalendarItem.DayTitleTemplateResourceKey}">
            <TextBlock Text="{Binding}" Foreground="{Soft}" FontSize="12" HorizontalAlignment="Center" Margin="0,4,0,4"/>
          </DataTemplate>
        </ControlTemplate.Resources>
        <Grid x:Name="PART_Root">
          <StackPanel>
            <DockPanel Margin="0,0,0,4">
              <Button x:Name="PART_PreviousButton" DockPanel.Dock="Left" Style="{StaticResource CalNav}" Content="&#xE76B;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_NextButton" DockPanel.Dock="Right" Style="{StaticResource CalNav}" Content="&#xE76C;" FontFamily="Segoe MDL2 Assets" FontSize="11"/>
              <Button x:Name="PART_HeaderButton" Style="{StaticResource CalNav}" FontWeight="SemiBold"/>
            </DockPanel>
            <Grid>
            <Grid x:Name="PART_MonthView" Visibility="Visible">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            <Grid x:Name="PART_YearView" Visibility="Hidden">
              <Grid.RowDefinitions><RowDefinition/><RowDefinition/><RowDefinition/></Grid.RowDefinitions>
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/><ColumnDefinition/></Grid.ColumnDefinitions>
            </Grid>
            </Grid>
          </StackPanel>
          <Rectangle x:Name="PART_DisabledVisual" Visibility="Collapsed"/>
        </Grid>
        <ControlTemplate.Triggers>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Year">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
          <DataTrigger Binding="{Binding DisplayMode, RelativeSource={RelativeSource FindAncestor, AncestorType={x:Type Calendar}}}" Value="Decade">
            <Setter TargetName="PART_MonthView" Property="Visibility" Value="Collapsed"/><Setter TargetName="PART_YearView" Property="Visibility" Value="Visible"/>
          </DataTrigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Calendar">
      <Setter Property="CalendarItemStyle" Value="{StaticResource CalItem}"/>
      <Setter Property="CalendarDayButtonStyle" Value="{StaticResource CalDay}"/>
      <Setter Property="CalendarButtonStyle" Value="{StaticResource CalMonth}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Calendar">
        <StackPanel x:Name="PART_Root" Margin="4"><CalendarItem x:Name="PART_CalendarItem" Style="{TemplateBinding CalendarItemStyle}"/></StackPanel>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ClearBox" TargetType="TextBox" BasedOn="{StaticResource {x:Type TextBox}}">
      <Setter Property="Height" Value="32"/><Setter Property="Padding" Value="8,0,30,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <Grid>
            <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/>
            <Button x:Name="ClearX" Content="&#xE711;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Top"
                    Margin="0,4,4,0" Width="22" Height="22" Padding="0" Cursor="Hand" ToolTip="Clear" Focusable="False">
              <Button.Template><ControlTemplate TargetType="Button">
                <Border x:Name="C" Background="Transparent" CornerRadius="4"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
                <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="C" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
              </ControlTemplate></Button.Template>
            </Button>
          </Grid>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="Text" Value=""><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsReadOnly" Value="True"><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/><Setter TargetName="ClearX" Property="Visibility" Value="Collapsed"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style x:Key="MiniList" TargetType="ListBox">
      <Setter Property="BorderThickness" Value="1"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="Background" Value="{Field}"/><Setter Property="Padding" Value="3"/>
      <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Disabled"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBox">
        <Border Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
          <ScrollViewer Focusable="False" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
        </Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="MsgYes" Style="{StaticResource Accent}" MinWidth="84" IsDefault="True"/>
      <Button x:Name="MsgNo" MinWidth="84" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppMessage {
    <# A message, or a question (with -NoText: $true for the first button). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $yes = $w.FindName('MsgYes'); $no = $w.FindName('MsgNo')
    $yes.Content = $YesText
    if ($NoText) { $no.Content = $NoText } else { $no.Visibility = 'Collapsed'; $yes.Margin = '0'; $yes.IsCancel = $true }
    $script:MsgAnswer = $false
    $yes.Add_Click({ $script:MsgAnswer = $true; [Windows.Window]::GetWindow($this).Close() })
    $no.Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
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
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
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
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Football-Season-Tracker.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = $script:Description
    $w.FindName('AboutData').Text         = "Seasons, matches and settings: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  ·  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Football Season Tracker keeps a football team's season in one place: the fixtures as they come out, then the scores, the crowds and where the team was in the league after each game. It adds up the league record (played, won, drawn, lost, goals and points), home and away, shows the form, draws the league position over the season, and keeps the crowds, top scorers and records. Each season is kept, so you can look back at any of them.
## Starting a season
Season..., New season... asks for the season (such as 2026-27), the team you follow and its league (such as League Two).
- Matches in that competition count for the league record and the position chart; cup games and friendlies are kept too, and counted under All competitions.
- Teams in the league sets the bottom of the chart, and Promotion places and Relegation places shade the top and bottom of it.
- Points for a win is 3 unless you change it.
A new season starts with the same team and league as the one open, so only the season needs changing. The Season box at the top switches between seasons.

=== Matches
## Adding matches
Add match (or Ctrl+N) opens a match: the date (type it, such as 12/12/2026 or Sat 12 Dec, or press the calendar button), the kick-off, home, away or neutral ground, the opponents and the competition (the arrows list the teams and competitions you've used). Leave the score empty until the game is played.
- Save, add another saves it and starts the next one a week later with the same kick-off and competition, the quick way to put in a whole fixture list.
- While a season has no matches yet, the empty list has Add a match too.
## After the game
Pick it and press Change... (or Enter, or a double-click) to put in the score, the crowd, the league position after the game and the goalscorers (such as Smith 2, Jones (pen), og).
- A score note is for things like after extra time, won 4-3 on penalties.
- Tick Postponed (or called off) for a game that's put off, and change its date when it's put back on.
## The list
- All matches shows the season in date order, Results shows the scores with the latest first, Still to play shows the fixtures left, and Home and Away show those only.
- Each result has a W, D or L in green, orange or red.
- Competition shows one competition only.
- Find shows only the matches with all the words you type (opponents, competition, scorers, notes, or a month such as March); Clear empties it.
The banner at the top shows the next match when it's within a week (Settings changes how far ahead), the last result, and any games that have been played with no score put in yet.

=== The season
## The season so far
The panel on the right shows:
- the match you picked,
- the league record (all, home and away), and the position now with the highest and lowest of the season,
- the form (the last six results),
- the league position chart (hover over a dot for the game, click it to pick that game),
- the league table,
- the crowds (home average, biggest and smallest, away average),
- the top scorers, records (biggest win, heaviest defeat, runs and clean sheets) and how each competition went.
## The league table
The League table section shows the latest table you've saved for the season, with your team picked out and the promotion and relegation places marked (from the season's settings). Add the table... (or Change the table...) opens it.
- Copy a table from a website or spreadsheet and press Paste a table, or Import a file... for a CSV or Excel file, or type it, one team a line: position, team, played, won, drawn, lost, for, against, goal difference, points (such as 4  Bury  23  16  6  1  32  6  +26  54).
- Fewer numbers are fine: with just played and points, or played, goal difference and points, the rest is left empty.
- Start from teams you've played lists every league team on your fixture list, Fill my row from my results puts in your team's numbers from your league matches up to the table's date, and Tidy up lines the columns up.
- The As at box is the table's date (a line such as As at 6/12/2026 in what you paste or import fills it in).
Each table is kept by its date, so you can save one every week and look back at earlier ones; saving on a date already kept replaces that table. The printable season page has the latest table too.

=== Importing
## Importing a fixture list
Import... opens a small menu: a fixture list or results, the CSV layout with an example file, and (once a season is open) the league table and its CSV layout.
A fixture list or results reads a season from a spreadsheet: a CSV file, or an Excel workbook when Excel is on the PC.
- Headings in the first rows (such as Date, KO, Venue or H/A, Opponent, Competition, Score, Att and Position) say what each column is; a column with no heading is worked out from what's in it.
- Dates can be full dates, or a day alone (Sat 7) under a month name (August).
- Scores can be in one cell (2-1) or across three (2, -, 1). Say whether the scores are written with your team's goals first or the home team's first; when the sheet has a won and lost column, the app works it out.
- The list shows what will be imported before anything changes. A match already in the season on the same day against the same team is brought up to date, not added twice.
While a season has no matches yet, Import a fixture list... in the empty list goes straight to picking the file.
## CSV layouts
The CSV layout buttons (in the Import window and in the League table window) show exactly how each file should be set out, and Show the example file opens the examples folder that comes with the app: Fixtures and results example.csv and League table example.csv. Copy one and fill in your own matches or table. In Excel, set the columns out the same way and use Save As, CSV (Comma delimited); an Excel workbook laid out the same way works too.

=== More
## Export and backups
- Export... saves the season as a spreadsheet (CSV, opens in Excel), as a page to read or print (it opens in your browser, with the record, the position chart, every match, crowds and scorers), or the fixtures still to play as a calendar file (.ics) for Outlook, Google Calendar or a phone.
- Backup... saves every season as one zip file, and Restore a backup puts one back (what you had is saved first in the Backups folder, just in case).
## Settings
Settings has how many days ahead the next match shows at the top, and the look (Light, Dark or the same as Windows; the look is used from the next start). Settings stays open after Save, so you can change something else; Close shuts it.
## Where your seasons are kept
Everything is kept on this PC in %APPDATA%\Football Season Tracker: seasons.json, settings.json and the Backups folder. About shows the full path. Nothing is sent anywhere.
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
'@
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

#region DATA
# ---------------------------------------------------------------------------
#  Seasons and matches: seasons.json in the data folder
# ---------------------------------------------------------------------------
$script:UK = [Globalization.CultureInfo]::GetCultureInfo('en-GB')
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:Seasons = New-Object 'System.Collections.Generic.List[object]'
$script:Season = $null
$script:MonthNames = @('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December')
$script:DefaultCompetitions = @('League', 'FA Cup', 'League Cup', 'Friendly')

function Get-Today {
    <# Today (FST_TODAY sets a made-up today, for tests and screenshots). #>
    if ($env:FST_TODAY) { $d = [datetime]::MinValue; if ([datetime]::TryParseExact($env:FST_TODAY, 'yyyy-MM-dd', $script:Inv, 'None', [ref]$d)) { return $d } }
    return (Get-Date).Date
}

function Get-Int($Value) { $n = 0; if ([int]::TryParse("$Value", [ref]$n)) { return $n }; return 0 }
function Get-NumberOrBlank($Value) { if ("$Value" -match '^\d+$') { return [int]$Value }; return '' }
function New-List($Items) {
    $l = New-Object System.Collections.ArrayList
    foreach ($x in @($Items)) { if ($null -ne $x) { [void]$l.Add($x) } }
    return , $l
}
function New-Id { return [guid]::NewGuid().ToString('N') }

function Get-SeasonNameFor([datetime]$Date) {
    <# The season a date falls in: July to December starts a season, January to June ends one ('2026-27'). #>
    $y = if ($Date.Month -ge 7) { $Date.Year } else { $Date.Year - 1 }
    return '{0}-{1:00}' -f $y, (($y + 1) % 100)
}
function Get-SeasonStartYear($Season) {
    <# The year a season starts in, from its name ('2026-27' -> 2026), or from today. #>
    if ($Season -and "$($Season.Name)" -match '(19|20)\d{2}') { return [int]$Matches[0] }
    $t = Get-Today; if ($t.Month -ge 7) { return $t.Year } else { return $t.Year - 1 }
}

function ConvertTo-Match($o) {
    <# A match from seasons.json (or a fresh one), with every field present. #>
    $venue = "$($o.Venue)".ToUpperInvariant()
    return [pscustomobject][ordered]@{
        Id = if ($o.Id) { [string]$o.Id } else { New-Id }
        Date = if ("$($o.Date)" -match '^\d{4}-\d{2}-\d{2}$') { [string]$o.Date } else { (Get-Today).ToString('yyyy-MM-dd') }
        KickOff = if ("$($o.KickOff)" -match '^\d{2}:\d{2}$') { [string]$o.KickOff } else { '' }
        Venue = if ($venue -in 'H', 'A', 'N') { $venue } else { '' }
        Opponent = [string]$o.Opponent; Competition = [string]$o.Competition
        For = Get-NumberOrBlank $o.For; Against = Get-NumberOrBlank $o.Against
        Postponed = [bool]$o.Postponed; ScoreNote = [string]$o.ScoreNote
        Attendance = Get-NumberOrBlank $o.Attendance; Position = Get-NumberOrBlank $o.Position
        Scorers = [string]$o.Scorers; Notes = [string]$o.Notes
    }
}

function ConvertTo-Season($o) {
    $s = [pscustomobject][ordered]@{
        Id = if ($o.Id) { [string]$o.Id } else { New-Id }
        Name = [string]$o.Name; Team = [string]$o.Team; League = [string]$o.League
        Teams = Get-Int $o.Teams; Up = Get-Int $o.Up; Down = Get-Int $o.Down
        WinPoints = if ((Get-Int $o.WinPoints) -gt 0) { Get-Int $o.WinPoints } else { 3 }
        Notes = [string]$o.Notes
        Matches = $null
        Tables = $null
    }
    $s.Matches = New-List @(foreach ($m in @($o.Matches)) { if ($m -and $m.Opponent) { ConvertTo-Match $m } })
    $s.Tables = New-List @(foreach ($t in @($o.Tables)) { if ($t -and $t.Rows) { ConvertTo-Table $t } })
    return $s
}

function Read-Seasons {
    $script:Seasons.Clear()
    if (-not (Test-Path -LiteralPath $script:SeasonsPath)) { return }
    $raw = Get-Content -LiteralPath $script:SeasonsPath -Raw -Encoding UTF8
    if (-not "$raw".Trim()) { return }
    foreach ($o in @($raw | ConvertFrom-Json)) { foreach ($x in @($o)) { if ($x.Name) { $script:Seasons.Add((ConvertTo-Season $x)) } } }
}

function Save-Seasons {
    $json = if ($script:Seasons.Count) { ConvertTo-Json -InputObject $script:Seasons.ToArray() -Depth 8 } else { '[]' }
    $tmp = "$script:SeasonsPath.tmp"
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding $false))
    if (Test-Path -LiteralPath $script:SeasonsPath) { [IO.File]::Replace($tmp, $script:SeasonsPath, [NullString]::Value) } else { [IO.File]::Move($tmp, $script:SeasonsPath) }
}

function Get-MatchDate($Match) { return [datetime]::ParseExact($Match.Date, 'yyyy-MM-dd', $script:Inv) }
function Get-SortedMatch($Season) { if (-not $Season) { return @() }; return @($Season.Matches | Sort-Object Date, KickOff) }
function Test-Played($Match) { return (-not $Match.Postponed -and "$($Match.For)" -ne '' -and "$($Match.Against)" -ne '') }
function Get-Outcome($Match) {
    if (-not (Test-Played $Match)) { return '' }
    if ($Match.For -gt $Match.Against) { return 'W' } elseif ($Match.For -lt $Match.Against) { return 'L' } else { return 'D' }
}
function Test-LeagueMatch($Season, $Match) {
    <# League games count for the table: the season's league, or a match with no competition given. #>
    if (-not $Season.League) { return $true }
    return (-not $Match.Competition -or $Match.Competition -eq $Season.League)
}
function Get-TeamName($Season) { if ($Season -and $Season.Team) { return $Season.Team } else { return 'Us' } }
function Get-CompetitionName($Season, $Match) { if ($Match.Competition) { return $Match.Competition } elseif ($Season.League) { return $Season.League } else { return 'League' } }

function Format-Ordinal([int]$N) {
    $suffix = if (($N % 100) -in 11, 12, 13) { 'th' } else { switch ($N % 10) { 1 { 'st' } 2 { 'nd' } 3 { 'rd' } default { 'th' } } }
    return "$N$suffix"
}
function Format-Number($N) { if ("$N" -eq '') { return '' }; return ([int]$N).ToString('N0', $script:UK) }
function Format-Plural([int]$N, [string]$One, [string]$Many) { if ($N -eq 1) { return "1 $One" }; if (-not $Many) { $Many = "$($One)s" }; return "$N $Many" }

function Get-Record($Season, $List) {
    <# Played, won, drawn, lost, goals for and against, goal difference and points for a list of matches. #>
    $r = [ordered]@{ P = 0; W = 0; D = 0; L = 0; F = 0; A = 0; GD = 0; Pts = 0 }
    foreach ($m in @($List)) {
        if (-not (Test-Played $m)) { continue }
        $r.P++; $r.F += $m.For; $r.A += $m.Against
        switch (Get-Outcome $m) { 'W' { $r.W++ } 'D' { $r.D++ } 'L' { $r.L++ } }
    }
    $r.GD = $r.F - $r.A
    $r.Pts = $r.W * $(if ($Season) { $Season.WinPoints } else { 3 }) + $r.D
    return $r
}

function Format-Score($Match, [switch]$HomeFirst) {
    <# '2-1' (our goals first), or with -HomeFirst the home side's goals first. 'P-P' when postponed. #>
    if ($Match.Postponed) { return 'P-P' }
    if (-not (Test-Played $Match)) { return '' }
    $dash = [char]0x2013
    if ($HomeFirst -and $Match.Venue -eq 'A') { return "$($Match.Against)$dash$($Match.For)" }
    return "$($Match.For)$dash$($Match.Against)"
}

function Get-MatchLine($Season, $Match) {
    <# 'Millbrook Town 2-1 Kestrel Park': the home side first, the score in the middle (or 'v' when not played). #>
    $us = Get-TeamName $Season
    $mid = if (Test-Played $Match) { Format-Score $Match -HomeFirst } else { 'v' }
    if ($Match.Venue -eq 'A') { return "$($Match.Opponent) $mid $us" }
    return "$us $mid $($Match.Opponent)"
}

function Get-VenueWord([string]$Venue) { switch ($Venue) { 'H' { 'Home' } 'A' { 'Away' } 'N' { 'Neutral ground' } default { '' } } }

function Get-ScorerTotal($List) {
    <# Goals per player from the Scorers boxes: 'Smith 2, Jones, Brown (pen)', 'Smith x2', 'Smith (2)', 'og' for own goals. #>
    $t = @{}
    foreach ($m in @($List)) {
        if (-not (Test-Played $m) -or -not $m.Scorers) { continue }
        foreach ($part in ("$($m.Scorers)" -split '[,;/]|\band\b|&')) {
            $p = $part.Trim() -replace '\((pen|p|penalty|pens)\)', '' -replace '\b\d{1,3}(\+\d+)?''', ''
            $p = $p.Trim()
            if (-not $p) { continue }
            $n = 1
            if ($p -match '^(.*?)\s*(?:x\s*(\d+)|\((\d+)\)|(\d+))\s*$') {
                $name = $Matches[1].Trim(); $num = @($Matches[2], $Matches[3], $Matches[4]) | Where-Object { $_ } | Select-Object -First 1
                if ($name -and $num) { $p = $name; $n = [int]$num }
            }
            if ($p -match '^(o\.?g\.?|own goals?)$') { $p = 'Own goals' }
            if ($p -notmatch '[A-Za-z]') { continue }
            $key = $p.ToLowerInvariant()
            if (-not $t.ContainsKey($key)) { $t[$key] = [pscustomobject]@{ Name = $p; Goals = 0; Games = 0 } }
            $t[$key].Goals += $n; $t[$key].Games++
        }
    }
    return @($t.Values | Sort-Object @{ Expression = 'Goals'; Descending = $true }, Name)
}

function Get-KnownOpponent {
    $a = @($script:Seasons | ForEach-Object { $_.Matches } | ForEach-Object { $_.Opponent } | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() })
    return @($a | Sort-Object -Unique)
}
function Get-KnownCompetition {
    $a = @($script:DefaultCompetitions) + @($script:Seasons | ForEach-Object { $_.League }) + @($script:Seasons | ForEach-Object { $_.Matches } | ForEach-Object { $_.Competition })
    return @($a | Where-Object { "$_".Trim() } | ForEach-Object { "$_".Trim() } | Sort-Object -Unique)
}

function ConvertFrom-KickOff([string]$Text) {
    <# '15:00', '3pm', '7.45pm', '1945' -> 'HH:mm'; '' for empty; $null if it can't be read. #>
    $t = "$Text".Trim().ToLowerInvariant() -replace '\s', ''
    if (-not $t) { return '' }
    if ($t -match '^(\d{1,2})(?:[:.](\d{2}))?(am|pm)?$' -or $t -match '^(\d{2})(\d{2})$') {
        $h = [int]$Matches[1]; $mi = if ($Matches[2]) { [int]$Matches[2] } else { 0 }
        if ($Matches[3] -eq 'pm' -and $h -lt 12) { $h += 12 } elseif ($Matches[3] -eq 'am' -and $h -eq 12) { $h = 0 }
        if (-not $Matches[3] -and -not $Matches[2] -and $t -notmatch '^\d{4}$') { return $null }   # a bare '3' is too vague
        if ($h -le 23 -and $mi -le 59) { return '{0:00}:{1:00}' -f $h, $mi }
    }
    return $null
}

function ConvertFrom-DateText([string]$Text, [int]$StartYear, [int]$Month) {
    <# A match date from what's typed or imported: 12/12/2026, 12 Dec 2026, 2026-12-12, Sat 12 Dec, 12/12, or a
       day alone ('Sat 12') when the month is known. A date with no year takes it from the season:
       July to December the year it starts, January to June the year after. $null if it can't be read. #>
    $t = ("$Text".Trim() -replace '(\d)(st|nd|rd|th)\b', '$1' -replace '\s+', ' ' -replace ',', '')
    if (-not $t) { return $null }
    $d = [datetime]::MinValue
    $full = 'dd/MM/yyyy', 'd/M/yyyy', 'd/M/yy', 'dd/MM/yy', 'd MMM yyyy', 'd MMMM yyyy', 'ddd d MMM yyyy', 'dddd d MMMM yyyy', 'ddd d MMMM yyyy', 'yyyy-MM-dd', 'd-M-yyyy', 'd.M.yyyy', 'dd/MM/yyyy HH:mm', 'd/M/yyyy H:mm', 'yyyy-MM-dd HH:mm', 'yyyy-MM-ddTHH:mm:ss'
    foreach ($f in $full) { if ([datetime]::TryParseExact($t, $f, $script:UK, 'AllowWhiteSpaces', [ref]$d)) { return $d.Date } }
    $yearFor = { param($mo) if ($mo -ge 7) { $StartYear } else { $StartYear + 1 } }
    $t2 = $t -replace '^(mon|tue|wed|thu|fri|sat|sun)[a-z]*\.? ', ''
    if ($t2 -match '^(\d{1,2})[/.-](\d{1,2})$') { $dd = [int]$Matches[1]; $mm = [int]$Matches[2] }
    elseif ($t2 -match '^(\d{1,2}) ([a-z]{3,9})$' -and (Get-MonthNumber $Matches[2])) { $dd = [int]$Matches[1]; $mm = Get-MonthNumber $Matches[2] }
    elseif ($t2 -match '^([a-z]{3,9}) (\d{1,2})$' -and (Get-MonthNumber $Matches[1])) { $dd = [int]$Matches[2]; $mm = Get-MonthNumber $Matches[1] }
    elseif ($t2 -match '^(\d{1,2})$' -and $Month -and $t -ne $t2) { $dd = [int]$Matches[1]; $mm = $Month }   # 'Sat 7' under a month heading
    else { return $null }
    if ($mm -lt 1 -or $mm -gt 12) { return $null }
    $yy = & $yearFor $mm
    if ($dd -lt 1 -or $dd -gt [datetime]::DaysInMonth($yy, $mm)) { return $null }
    return (New-Object datetime $yy, $mm, $dd)
}
function Get-MonthNumber([string]$Text) {
    $t = "$Text".Trim().ToLowerInvariant()
    if ($t.Length -lt 3) { return 0 }
    for ($i = 0; $i -lt 12; $i++) { $m = $script:MonthNames[$i].ToLowerInvariant(); if ($m -eq $t -or ($t.Length -ge 3 -and $m.StartsWith($t) -and $t.Length -le $m.Length) -or ($t -eq 'sept' -and $i -eq 8)) { return $i + 1 } }
    return 0
}
#endregion DATA

#region FORMS
# ---------------------------------------------------------------------------
#  Add or change a season or a match; Settings
# ---------------------------------------------------------------------------
function New-MenuResource([Windows.FrameworkElement]$Anchor) {
    <# A pop-up isn't inside the window, so it gets the window's styles this way. #>
    $rd = New-Object Windows.ResourceDictionary
    $win = [Windows.Window]::GetWindow($Anchor)
    if ($win) { $rd.MergedDictionaries.Add($win.Resources) }
    return $rd
}

function Show-ValueMenu {
    <# A drop-down of earlier values under a small arrow button; picking one fills the box. #>
    param([Windows.Controls.Button]$Button, [Windows.Controls.TextBox]$Box, [string[]]$Values, [string]$Empty)
    $menu = New-Object Windows.Controls.ContextMenu
    $menu.Resources = New-MenuResource $Button
    $menu.MaxHeight = 420
    if (-not $Values.Count) { $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $Empty; $mi.IsEnabled = $false; [void]$menu.Items.Add($mi) }
    foreach ($v in $Values) {
        $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $v; $mi.Tag = $Box
        $mi.Add_Click({ $this.Tag.Text = [string]$this.Header; $this.Tag.Focus() | Out-Null; $this.Tag.CaretIndex = $this.Tag.Text.Length })
        [void]$menu.Items.Add($mi)
    }
    $menu.PlacementTarget = $Box; $menu.Placement = 'Bottom'; $menu.MinWidth = $Box.ActualWidth
    $menu.IsOpen = $true
}

function Show-MenuOn([Windows.Controls.Button]$Button, [object[]]$Items) {
    <# A small menu under a button: pairs of 'Text', { action } ($null action = a greyed line). #>
    $menu = New-Object Windows.Controls.ContextMenu
    $menu.Resources = New-MenuResource $Button
    for ($n = 0; $n -lt $Items.Count; $n += 2) {
        $mi = New-Object Windows.Controls.MenuItem; $mi.Header = $Items[$n]; $mi.Tag = $Items[$n + 1]
        if ($null -eq $Items[$n + 1]) { $mi.IsEnabled = $false } else { $mi.Add_Click({ $a = $this.Tag; Invoke-Safely { & $a } }) }
        [void]$menu.Items.Add($mi)
    }
    $menu.PlacementTarget = $Button; $menu.Placement = 'Bottom'
    $menu.IsOpen = $true
}

$script:SeasonXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="640" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,12,22,16">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="18"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel>
        <TextBlock Text="Season" Style="{StaticResource Label}"/>
        <TextBox x:Name="SeName" Style="{StaticResource ClearBox}" ToolTip="Such as 2026-27, or 2026 for a summer season"/>
        <TextBlock Text="Team" Style="{StaticResource Label}"/>
        <TextBox x:Name="SeTeam" Style="{StaticResource ClearBox}" ToolTip="The team you follow"/>
        <TextBlock Text="League" Style="{StaticResource Label}"/>
        <DockPanel>
          <Button x:Name="BtnLeague" DockPanel.Dock="Right" Style="{StaticResource Icon}" Content="&#xE70D;" Margin="6,0,0,0" ToolTip="Competitions you've used"/>
          <TextBox x:Name="SeLeague" Style="{StaticResource ClearBox}" ToolTip="Such as League Two. Matches in this competition count for the league record and position"/>
        </DockPanel>
        <TextBlock Text="Points for a win" Style="{StaticResource Label}"/>
        <TextBox x:Name="SeWin" Height="32" Width="80" HorizontalAlignment="Left"/>
      </StackPanel>
      <StackPanel Grid.Column="2">
        <TextBlock Text="Teams in the league" Style="{StaticResource Label}"/>
        <TextBox x:Name="SeTeams" Height="32" Width="80" HorizontalAlignment="Left" ToolTip="Such as 24 (or leave it empty): the bottom of the position chart"/>
        <TextBlock Text="Promotion places (top)" Style="{StaticResource Label}"/>
        <TextBox x:Name="SeUp" Height="32" Width="80" HorizontalAlignment="Left" ToolTip="Such as 3 (or leave it empty): shaded at the top of the position chart"/>
        <TextBlock Text="Relegation places (bottom)" Style="{StaticResource Label}"/>
        <TextBox x:Name="SeDown" Height="32" Width="80" HorizontalAlignment="Left" ToolTip="Such as 2 (or leave it empty): shaded at the bottom of the chart"/>
        <TextBlock Text="Notes" Style="{StaticResource Label}"/>
        <TextBox x:Name="SeNotes" Style="{StaticResource ClearBox}" Height="72" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6,30,6" VerticalScrollBarVisibility="Auto"/>
      </StackPanel>
    </Grid>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="SeMessage" Foreground="{Bad}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-EditSeason {
    <# The form for a new season ($Season = $null; $Like fills in the team and league) or an existing one. Returns the season saved, or $null. #>
    param($Season, $Like)
    $w = New-XamlWindow $script:SeasonXaml $script:Window
    $w.Title = if ($Season) { "Change the season: $($Season.Name)" } else { 'A new season' }
    $f = @{}
    foreach ($n in 'SeName', 'SeTeam', 'SeLeague', 'BtnLeague', 'SeWin', 'SeTeams', 'SeUp', 'SeDown', 'SeNotes', 'SeMessage', 'BtnSave', 'BtnCancel') { $f[$n] = $w.FindName($n) }
    $src = $Season
    if (-not $src) {
        $name = Get-SeasonNameFor (Get-Today)
        if ($Like -and $Like.Name -eq $name -and $name -match '^(\d{4})') { $y = [int]$Matches[1] + 1; $name = '{0}-{1:00}' -f $y, (($y + 1) % 100) }
        $src = ConvertTo-Season ([pscustomobject]@{ Name = $name; Team = $(if ($Like) { $Like.Team }); League = $(if ($Like) { $Like.League }); Teams = $(if ($Like) { $Like.Teams })
                Up = $(if ($Like) { $Like.Up }); Down = $(if ($Like) { $Like.Down }); WinPoints = $(if ($Like) { $Like.WinPoints } else { 3 }) })
    }
    $f.SeName.Text = $src.Name; $f.SeTeam.Text = $src.Team; $f.SeLeague.Text = $src.League; $f.SeWin.Text = "$($src.WinPoints)"
    $f.SeTeams.Text = if ($src.Teams) { "$($src.Teams)" } else { '' }
    $f.SeUp.Text = if ($src.Up) { "$($src.Up)" } else { '' }
    $f.SeDown.Text = if ($src.Down) { "$($src.Down)" } else { '' }
    $f.SeNotes.Text = $src.Notes
    $f.BtnLeague.Add_Click({ Show-ValueMenu $f.BtnLeague $f.SeLeague (Get-KnownCompetition) 'None yet' })
    $f.BtnCancel.Add_Click({ $w.Close() })
    $state = @{ Saved = $null }
    $f.BtnSave.Add_Click({
            $name = $f.SeName.Text.Trim()
            if (-not $name) { $f.SeMessage.Text = 'Name the season, such as 2026-27.'; $f.SeName.Focus() | Out-Null; return }
            $twin = @($script:Seasons | Where-Object { $_ -ne $Season -and $_.Name -eq $name -and $_.Team -eq $f.SeTeam.Text.Trim() })
            if ($twin.Count) { $f.SeMessage.Text = "There's already a $name season for this team."; $f.SeName.Focus() | Out-Null; return }
            $nums = @{}
            foreach ($k in @(@('SeTeams', 'Teams in the league', 2, 99), @('SeUp', 'Promotion places', 1, 98), @('SeDown', 'Relegation places', 1, 98), @('SeWin', 'Points for a win', 1, 9))) {
                $t = $f[$k[0]].Text.Trim()
                if (-not $t -and $k[0] -ne 'SeWin') { $nums[$k[0]] = 0; continue }
                if ($t -notmatch '^\d{1,2}$' -or [int]$t -lt $k[2] -or [int]$t -gt $k[3]) { $f.SeMessage.Text = "$($k[1]): a number from $($k[2]) to $($k[3])$(if ($k[0] -ne 'SeWin') { ', or leave it empty' })."; $f[$k[0]].Focus() | Out-Null; return }
                $nums[$k[0]] = [int]$t
            }
            if ($nums.SeTeams -and $nums.SeUp + $nums.SeDown -ge $nums.SeTeams) { $f.SeMessage.Text = 'The promotion and relegation places add up to more than the teams in the league.'; $f.SeUp.Focus() | Out-Null; return }
            $t = if ($Season) { $Season } else { $src }
            $t.Name = $name; $t.Team = $f.SeTeam.Text.Trim(); $t.League = $f.SeLeague.Text.Trim()
            $t.Teams = $nums.SeTeams; $t.Up = $nums.SeUp; $t.Down = $nums.SeDown; $t.WinPoints = $nums.SeWin; $t.Notes = $f.SeNotes.Text.Trim()
            $state.Saved = $t
            $w.Close()
        })
    $w.Add_ContentRendered({ if ($Season) { $f.SeName.Focus() | Out-Null } elseif (-not $f.SeTeam.Text) { $f.SeTeam.Focus() | Out-Null } else { $f.SeName.Focus() | Out-Null; $f.SeName.SelectAll() } })
    [void]$w.ShowDialog()
    return $state.Saved
}

$script:MatchXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="800" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,10,22,16">
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="20"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="110"/></Grid.ColumnDefinitions>
          <StackPanel>
            <TextBlock Text="Date" Style="{StaticResource Label}"/>
            <DockPanel>
              <Button x:Name="BtnCal" DockPanel.Dock="Right" Style="{StaticResource Icon}" Content="&#xE787;" Margin="6,0,0,0" ToolTip="Pick the date on a calendar"/>
              <TextBox x:Name="MaDate" Height="32" ToolTip="Such as 12/12/2026 or Sat 12 Dec"/>
            </DockPanel>
            <Popup x:Name="CalPop" PlacementTarget="{Binding ElementName=MaDate}" Placement="Bottom" StaysOpen="False" AllowsTransparency="True">
              <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" Padding="6" Margin="0,4,0,0">
                <Calendar x:Name="CalPick"/>
              </Border>
            </Popup>
          </StackPanel>
          <StackPanel Grid.Column="2">
            <TextBlock Text="Kick-off" Style="{StaticResource Label}"/>
            <TextBox x:Name="MaKick" Height="32" ToolTip="Such as 15:00 or 7.45pm (or leave it empty)"/>
          </StackPanel>
        </Grid>
        <TextBlock x:Name="MaDay" Foreground="{Soft}" FontSize="12" Margin="2,4,0,0"/>
        <StackPanel Orientation="Horizontal" Margin="0,8,0,0">
          <RadioButton x:Name="MaHome" Content="Home" GroupName="Venue" Margin="0,2,22,0"/>
          <RadioButton x:Name="MaAway" Content="Away" GroupName="Venue" Margin="0,2,22,0"/>
          <RadioButton x:Name="MaNeutral" Content="Neutral ground" GroupName="Venue" Margin="0,2,0,0"/>
        </StackPanel>
        <TextBlock Text="Opponents" Style="{StaticResource Label}"/>
        <DockPanel>
          <Button x:Name="BtnOpp" DockPanel.Dock="Right" Style="{StaticResource Icon}" Content="&#xE70D;" Margin="6,0,0,0" ToolTip="Teams you've played"/>
          <TextBox x:Name="MaOpp" Style="{StaticResource ClearBox}"/>
        </DockPanel>
        <TextBlock Text="Competition" Style="{StaticResource Label}"/>
        <DockPanel>
          <Button x:Name="BtnComp" DockPanel.Dock="Right" Style="{StaticResource Icon}" Content="&#xE70D;" Margin="6,0,0,0" ToolTip="Competitions you've used"/>
          <TextBox x:Name="MaComp" Style="{StaticResource ClearBox}" ToolTip="Such as FA Cup. The season's league counts for the league record"/>
        </DockPanel>
        <TextBlock Text="Goalscorers" Style="{StaticResource Label}"/>
        <TextBox x:Name="MaScorers" Style="{StaticResource ClearBox}" ToolTip="Such as Smith 2, Jones (pen), og"/>
      </StackPanel>
      <StackPanel Grid.Column="2">
        <TextBlock Text="Score (leave empty until it's played)" Style="{StaticResource Label}"/>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="10"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <StackPanel>
            <TextBlock x:Name="MaForName" FontSize="12" Foreground="{Soft}" TextTrimming="CharacterEllipsis"/>
            <TextBox x:Name="MaFor" Height="32" Margin="0,3,0,0"/>
          </StackPanel>
          <StackPanel Grid.Column="2">
            <TextBlock x:Name="MaAgainstName" FontSize="12" Foreground="{Soft}" TextTrimming="CharacterEllipsis"/>
            <TextBox x:Name="MaAgainst" Height="32" Margin="0,3,0,0"/>
          </StackPanel>
        </Grid>
        <CheckBox x:Name="MaPostponed" Content="Postponed (or called off)" Margin="0,10,0,0"/>
        <TextBlock Text="Score note" Style="{StaticResource Label}"/>
        <TextBox x:Name="MaNote" Style="{StaticResource ClearBox}" ToolTip="Such as after extra time, won 4-3 on penalties"/>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="10"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <StackPanel>
            <TextBlock Text="Crowd" Style="{StaticResource Label}"/>
            <TextBox x:Name="MaAtt" Height="32" ToolTip="The attendance, such as 3,412 (or leave it empty)"/>
          </StackPanel>
          <StackPanel Grid.Column="2">
            <TextBlock Text="League position after" Style="{StaticResource Label}"/>
            <TextBox x:Name="MaPos" Height="32" ToolTip="Where the team was in the table after this game (or leave it empty)"/>
          </StackPanel>
        </Grid>
        <TextBlock Text="Notes or match report" Style="{StaticResource Label}"/>
        <TextBox x:Name="MaNotes" Style="{StaticResource ClearBox}" Height="84" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6,30,6" VerticalScrollBarVisibility="Auto"/>
      </StackPanel>
    </Grid>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSaveNext" Content="Save, add another" MinWidth="90" ToolTip="Save this one and start the next fixture (a week later)"/>
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="MaMessage" Foreground="{Bad}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Test-WholeNumber([string]$Text, [int]$Max) {
    <# '' (empty), a whole number up to Max (commas allowed), or $null when it can't be read. #>
    $t = "$Text".Trim() -replace '[,\s]', ''
    if (-not $t) { return '' }
    if ($t -notmatch '^\d{1,7}$' -or [int]$t -gt $Max) { return $null }
    return [int]$t
}

function Show-EditMatch {
    <# Add a match ($Match = $null; $Start fills it in) or change one. Returns @{ Saved; Next } (Next: Save, add another). #>
    param($Season, $Match, [hashtable]$Start)
    $w = New-XamlWindow $script:MatchXaml $script:Window
    $w.Title = if ($Match) { "Change: $(Get-MatchLine $Season $Match)" } else { "Add a match: $(Get-TeamName $Season), $($Season.Name)" }
    $f = @{}
    foreach ($n in 'MaDate', 'BtnCal', 'CalPop', 'CalPick', 'MaKick', 'MaDay', 'MaHome', 'MaAway', 'MaNeutral', 'MaOpp', 'BtnOpp', 'MaComp', 'BtnComp', 'MaScorers', 'MaForName', 'MaAgainstName', 'MaFor', 'MaAgainst',
        'MaPostponed', 'MaNote', 'MaAtt', 'MaPos', 'MaNotes', 'MaMessage', 'BtnSaveNext', 'BtnSave', 'BtnCancel') { $f[$n] = $w.FindName($n) }
    $src = if ($Match) { $Match } else { ConvertTo-Match ([pscustomobject]$(if ($Start) { $Start } else { @{} })) }
    $f.MaDate.Text = (Get-MatchDate $src).ToString('dd/MM/yyyy')
    $f.MaKick.Text = $src.KickOff
    switch ($src.Venue) { 'A' { $f.MaAway.IsChecked = $true } 'N' { $f.MaNeutral.IsChecked = $true } 'H' { $f.MaHome.IsChecked = $true } }
    $f.MaOpp.Text = $src.Opponent; $f.MaComp.Text = $src.Competition; $f.MaScorers.Text = $src.Scorers
    $f.MaFor.Text = "$($src.For)"; $f.MaAgainst.Text = "$($src.Against)"; $f.MaPostponed.IsChecked = $src.Postponed; $f.MaNote.Text = $src.ScoreNote
    $f.MaAtt.Text = Format-Number $src.Attendance; $f.MaPos.Text = "$($src.Position)"; $f.MaNotes.Text = $src.Notes
    $f.BtnSaveNext.Visibility = if ($Match) { 'Collapsed' } else { 'Visible' }
    $startYear = Get-SeasonStartYear $Season
    $showDay = {
        $d = ConvertFrom-DateText $f.MaDate.Text $startYear 0
        $f.MaDay.Text = if ($d) { $d.ToString('dddd d MMMM yyyy', $script:UK) } elseif ($f.MaDate.Text.Trim()) { 'Not a date yet: type it like 12/12/2026' } else { '' }
        $f.MaDay.Foreground = Get-Brush $(if ($d -or -not $f.MaDate.Text.Trim()) { 'Soft' } else { 'Bad' })
    }
    & $showDay
    $f.MaDate.Add_TextChanged({ & $showDay })
    $showNames = { $f.MaForName.Text = Get-TeamName $Season; $f.MaAgainstName.Text = if ($f.MaOpp.Text.Trim()) { $f.MaOpp.Text.Trim() } else { 'Opponents' } }
    & $showNames
    $f.MaOpp.Add_TextChanged({ & $showNames })
    $f.BtnCal.Add_Click({
            $d = ConvertFrom-DateText $f.MaDate.Text $startYear 0
            if (-not $d) { $d = Get-Today }
            $f.CalPick.SelectedDate = $d; $f.CalPick.DisplayDate = $d
            $f.CalPop.IsOpen = $true
        })
    $f.CalPick.Add_SelectedDatesChanged({ if ($f.CalPop.IsOpen -and $f.CalPick.SelectedDate) { $f.MaDate.Text = ([datetime]$f.CalPick.SelectedDate).ToString('dd/MM/yyyy'); $f.CalPop.IsOpen = $false } })
    $f.CalPick.Add_PreviewMouseUp({ if ([Windows.Input.Mouse]::Captured -is [Windows.Controls.Primitives.CalendarItem]) { [Windows.Input.Mouse]::Capture($null) | Out-Null } })   # one click picks (no second click needed to leave the calendar)
    $f.BtnOpp.Add_Click({ Show-ValueMenu $f.BtnOpp $f.MaOpp (Get-KnownOpponent) 'No teams yet' })
    $f.BtnComp.Add_Click({ Show-ValueMenu $f.BtnComp $f.MaComp (Get-KnownCompetition) 'None yet' })
    $f.BtnCancel.Add_Click({ $w.Close() })
    $state = @{ Saved = $null; Next = $false }
    $save = {
        param([bool]$Next)
        $f.MaMessage.Text = ''
        $d = ConvertFrom-DateText $f.MaDate.Text $startYear 0
        if (-not $d) { $f.MaMessage.Text = 'The date can''t be read: type it like 12/12/2026.'; $f.MaDate.Focus() | Out-Null; return }
        $ko = ConvertFrom-KickOff $f.MaKick.Text
        if ($null -eq $ko) { $f.MaMessage.Text = 'The kick-off can''t be read: type it like 15:00 or 7.45pm, or leave it empty.'; $f.MaKick.Focus() | Out-Null; return }
        $opp = $f.MaOpp.Text.Trim()
        if (-not $opp) { $f.MaMessage.Text = 'Who are the opponents?'; $f.MaOpp.Focus() | Out-Null; return }
        $gf = Test-WholeNumber $f.MaFor.Text 99; $ga = Test-WholeNumber $f.MaAgainst.Text 99
        if ($null -eq $gf) { $f.MaMessage.Text = 'The score: a number of goals, such as 2.'; $f.MaFor.Focus() | Out-Null; return }
        if ($null -eq $ga) { $f.MaMessage.Text = 'The score: a number of goals, such as 1.'; $f.MaAgainst.Focus() | Out-Null; return }
        if (("$gf" -eq '') -ne ("$ga" -eq '')) { $f.MaMessage.Text = 'Fill in both sides of the score, or neither.'; $(if ("$gf" -eq '') { $f.MaFor } else { $f.MaAgainst }).Focus() | Out-Null; return }
        $att = Test-WholeNumber $f.MaAtt.Text 999999
        if ($null -eq $att) { $f.MaMessage.Text = 'The crowd: a number, such as 3412, or leave it empty.'; $f.MaAtt.Focus() | Out-Null; return }
        $pos = Test-WholeNumber $f.MaPos.Text 99
        if ($null -eq $pos -or ("$pos" -ne '' -and ($pos -lt 1 -or ($Season.Teams -and $pos -gt $Season.Teams)))) {
            $f.MaMessage.Text = "League position: a number from 1 to $(if ($Season.Teams) { $Season.Teams } else { 99 }), or leave it empty."; $f.MaPos.Focus() | Out-Null; return
        }
        $t = if ($Match) { $Match } else { $src }
        $t.Date = $d.ToString('yyyy-MM-dd'); $t.KickOff = $ko
        $t.Venue = if ($f.MaHome.IsChecked) { 'H' } elseif ($f.MaAway.IsChecked) { 'A' } elseif ($f.MaNeutral.IsChecked) { 'N' } else { '' }
        $t.Opponent = $opp; $t.Competition = $f.MaComp.Text.Trim(); $t.Scorers = $f.MaScorers.Text.Trim()
        $t.For = $gf; $t.Against = $ga; $t.Postponed = [bool]$f.MaPostponed.IsChecked; $t.ScoreNote = $f.MaNote.Text.Trim()
        $t.Attendance = $att; $t.Position = $pos; $t.Notes = $f.MaNotes.Text.Trim()
        $state.Saved = $t; $state.Next = $Next
        $w.Close()
    }
    $f.BtnSave.Add_Click({ & $save $false })
    $f.BtnSaveNext.Add_Click({ & $save $true })
    $w.Add_ContentRendered({ if ($Match -or $f.MaOpp.Text) { $f.MaFor.Focus() | Out-Null } else { $f.MaOpp.Focus() | Out-Null } })
    [void]$w.ShowDialog()
    return $state
}

$script:SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="540" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,8,22,16">
    <TextBlock Text="Next match" Style="{StaticResource Section}"/>
    <DockPanel Margin="0,4,0,0">
      <TextBox x:Name="StNext" DockPanel.Dock="Right" Width="70" Height="32"/>
      <TextBlock Text="Show the next match at the top this many days before" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
    <TextBlock Text="Look" Style="{StaticResource Section}"/>
    <StackPanel Orientation="Horizontal">
      <RadioButton x:Name="StLight" Content="Light" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StDark" Content="Dark" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StSystem" Content="The same as Windows" GroupName="Look" Margin="0,4,0,0"/>
    </StackPanel>
    <TextBlock Text="The look is used the next time the app starts." Foreground="{Soft}" FontSize="12" Margin="0,10,0,0"/>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="BtnClose" Content="Close" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-Settings {
    <# Settings: stays open after Save (house rule); Close shuts it. #>
    $w = New-XamlWindow $script:SettingsXaml $script:Window
    $w.Title = 'Settings'
    $f = @{}
    foreach ($n in 'StNext', 'StLight', 'StDark', 'StSystem', 'StMessage', 'BtnSave', 'BtnClose') { $f[$n] = $w.FindName($n) }
    $f.StNext.Text = $script:Settings.NextDays
    switch ($script:Settings.Look) { 'Dark' { $f.StDark.IsChecked = $true } 'System' { $f.StSystem.IsChecked = $true } default { $f.StLight.IsChecked = $true } }
    $clear = { $f.StMessage.Text = '' }
    $f.StNext.Add_TextChanged($clear)
    foreach ($b in $f.StLight, $f.StDark, $f.StSystem) { $b.Add_Click($clear) }
    $f.BtnClose.Add_Click({ $w.Close() })
    $f.BtnSave.Add_Click({
            if ($f.StNext.Text.Trim() -notmatch '^\d{1,3}$') { $f.StMessage.Foreground = Get-Brush 'Bad'; $f.StMessage.Text = 'Next match: a number of days, such as 7.'; $f.StNext.Focus() | Out-Null; return }
            $script:Settings.NextDays = $f.StNext.Text.Trim()
            $script:Settings.Look = if ($f.StDark.IsChecked) { 'Dark' } elseif ($f.StSystem.IsChecked) { 'System' } else { 'Light' }
            Save-AppSetting
            Show-Matches
            $f.StMessage.Foreground = Get-Brush 'Good'
            $f.StMessage.Text = if ($script:Settings.Look -ne $script:StartLook) { 'Saved. The new look is used the next time the app starts.' } else { 'Saved.' }
        })
    [void]$w.ShowDialog()
}
#endregion FORMS

#region IMPORT
# ---------------------------------------------------------------------------
#  Import a fixture list from a spreadsheet (CSV, or Excel when it's installed)
# ---------------------------------------------------------------------------
function Read-CsvRow([string]$Path) {
    <# Every row of a CSV (or tab-separated) file as an array of cells. #>
    Add-Type -AssemblyName Microsoft.VisualBasic
    $first = @(Get-Content -LiteralPath $Path -TotalCount 5 -Encoding UTF8) -join "`n"
    $p = New-Object Microsoft.VisualBasic.FileIO.TextFieldParser $Path, ([Text.Encoding]::UTF8)
    try {
        $p.TextFieldType = 'Delimited'
        $p.SetDelimiters($(if ($first.Contains("`t") -and -not $first.Contains(',')) { "`t" } elseif (($first.Split(';').Count) -gt ($first.Split(',').Count)) { ';' } else { ',' }))
        $p.HasFieldsEnclosedInQuotes = $true
        $rows = New-Object System.Collections.ArrayList; $bad = 0
        while (-not $p.EndOfData -and $rows.Count -lt 2000) {
            try { [void]$rows.Add([string[]]$p.ReadFields()) } catch { [void]$rows.Add([string[]]@()); $bad++; if ($bad -le 3) { Write-AppLog "Couldn't read a line of $($Path): $($_.Exception.Message)" } }
        }
        return , $rows
    } finally { $p.Close() }
}

function Read-ExcelSheet([string]$Path) {
    <# Every sheet of an Excel workbook (read through Excel itself, read-only), as @{ Name; Rows }. Values are read
       as Excel shows them, so dates and times come through as on screen. Throws when Excel isn't installed. #>
    $xl = $null; $wb = $null
    try {
        try { $xl = New-Object -ComObject Excel.Application } catch { throw 'Excel isn''t installed on this PC. Save the sheet as CSV in your spreadsheet program and import that instead.' }
        $xl.Visible = $false; $xl.DisplayAlerts = $false
        $wb = $xl.Workbooks.Open($Path, 0, $true)
        $sheets = New-Object System.Collections.ArrayList
        foreach ($ws in $wb.Worksheets) {
            $used = $ws.UsedRange
            $r0 = $used.Row; $c0 = $used.Column
            $nr = [Math]::Min($used.Rows.Count, 600); $nc = [Math]::Min($used.Columns.Count, 30)
            $vals = $used.Value2
            $rows = New-Object System.Collections.ArrayList
            for ($k = 1; $k -lt $r0; $k++) { [void]$rows.Add([string[]]@()) }   # rows above the used range, so row numbers match the sheet
            for ($r = 1; $r -le $nr; $r++) {
                $cells = New-Object string[] ($nc + $c0 - 1)
                for ($c = 1; $c -le $nc; $c++) {
                    $v = if ($nr -eq 1 -and $nc -eq 1) { $vals } else { $vals[$r, $c] }
                    if ($null -eq $v -or "$v" -eq '') { $cells[$c + $c0 - 2] = ''; continue }
                    $cells[$c + $c0 - 2] = if ($v -is [double]) { [string]$ws.Cells.Item($r + $r0 - 1, $c + $c0 - 1).Text } else { [string]$v }
                }
                [void]$rows.Add($cells)
            }
            [void]$sheets.Add(@{ Name = [string]$ws.Name; Rows = $rows })
        }
        return , $sheets
    } finally {
        if ($wb) { try { $wb.Close($false) } catch { Write-Verbose 'workbook already closed' } }
        if ($xl) { try { $xl.Quit() } catch { Write-Verbose 'Excel already gone' }; [void][Runtime.InteropServices.Marshal]::ReleaseComObject($xl) }
        [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    }
}

$script:ImportHeads = [ordered]@{
    Date = '^(date|day|match date|when)$'
    KickOff = '^(ko|k\.o\.?|kick[- ]?off|time|ko time)$'
    Venue = '^(v|ven|venue|h/a|h ?or ?a|ha|home/away|home or away|h/a/n)$'
    Opponent = '^(opponents?|opposition|versus|vs\.?|v team|team|club|against)$'
    Competition = '^(comp|comp\.|competition|tournament|league|cup|type)$'
    Outcome = '^(w/d/l|wdl|w-d-l|win,? draw,? lose|win,? draw,? loss|win/draw/loss|outcome|won/lost)$'
    Score = '^(score|result|res|ft|full[- ]?time|final score)$'
    For = '^(for|gf|goals for|us|f)$'
    Against = '^(ga|goals against|them|a)$'
    Attendance = '^(att\.?|attendance|crowd|gate)$'
    Position = '^(pos\.?|position|table|lp|league position|place)$'
    Scorers = '^(scorers?|goalscorers?|goal ?scorers|goals)$'
    Notes = '^(notes?|report|mr|match report|comments?|remarks)$'
}

function Get-CellKind([string]$Value) {
    $v = "$Value".Trim().ToLowerInvariant()
    if (-not $v) { return '' }
    if (Get-MonthNumber $v) { if ($v.Length -ge 3 -and $v -notmatch '\d') { return 'Month' } }
    if ($v -match '^(mon|tue|wed|thu|fri|sat|sun)[a-z]*\.?,? \d{1,2}(st|nd|rd|th)?( [a-z]{3,9})?( \d{2,4})?$' -or $v -match '^\d{1,2}[/.-]\d{1,2}([/.-]\d{2,4})?$' -or $v -match '^\d{4}-\d{2}-\d{2}') { return 'Date' }
    if ($v -match '^\d{1,2}[:.]\d{2}( ?[ap]m)?$' -or $v -match '^\d{1,2} ?[ap]m$') { return 'Time' }
    if ($v -match '^(h|a|n|home|away|neutral)$') { return 'Venue' }
    if ($v -match '^(w|d|l|won|lost|drew|draw|lose|win|loss)$') { return 'Outcome' }
    if ($v -match '^\d+ ?[-–:] ?\d+') { return 'Score' }
    return 'Text'
}

function ConvertFrom-FixtureRow {
    <# Reads a sheet's rows into matches. Headings are matched by name (Date, KO, Venue, Opponent, Competition,
       Score, Att, Position ...); columns without one are worked out from what's in them. A row holding a month
       name (August) sets the month for dates written as a day alone ('Sat 7').
       Returns @{ Matches; Skipped; Columns; Outcome } (Outcome: whether a Won/Lost column was found). #>
    param($Rows, [int]$StartYear, [string]$Order = 'Ours')
    $rows = @($Rows)
    $width = 0; foreach ($r in $rows) { if ($r -and $r.Count -gt $width) { $width = $r.Count } }
    $cell = { param($r, $c) if ($r -and $c -ge 0 -and $c -lt $r.Count -and $null -ne $r[$c]) { "$($r[$c])".Trim() } else { '' } }
    # Find the heading row: the first (of the first 20) with an opponents heading.
    $head = -1; $col = @{}
    for ($i = 0; $i -lt [Math]::Min(20, $rows.Count) -and $head -lt 0; $i++) {
        $found = @{}
        for ($c = 0; $c -lt $width; $c++) {
            $h = (& $cell $rows[$i] $c).ToLowerInvariant() -replace '\s+', ' '
            if (-not $h) { continue }
            foreach ($k in $script:ImportHeads.Keys) { if (-not $found.ContainsKey($k) -and $h -match $script:ImportHeads[$k]) { $found[$k] = $c; break } }
        }
        if ($found.ContainsKey('Opponent') -or ($found.ContainsKey('Date') -and $found.Count -ge 3)) { $head = $i; $col = $found }
    }
    # 'Against' as a heading is the opponents when there's no opponents heading; 'Result' holding W/D/L is the outcome.
    $body = @(if ($head -ge 0) { $rows[($head + 1)..($rows.Count - 1)] } else { $rows }) | Where-Object { $_ }
    $kinds = @{}
    for ($c = 0; $c -lt $width; $c++) {
        $count = @{}; $n = 0
        foreach ($r in ($body | Select-Object -First 80)) { $k = Get-CellKind (& $cell $r $c); if ($k) { $n++; $count[$k] = 1 + [int]$count[$k] } }
        $kinds[$c] = @{ N = $n; Count = $count }
    }
    $share = { param($c, $k) if ($kinds[$c].N) { [int]$kinds[$c].Count[$k] / $kinds[$c].N } else { 0 } }
    if ($col.ContainsKey('Score') -and (& $share $col.Score 'Outcome') -gt 0.5 -and -not $col.ContainsKey('Outcome')) { $col.Outcome = $col.Score; $col.Remove('Score') }
    $taken = { param($c) $col.Values -contains $c }
    $guess = @(@('Date', 'Date'), @('KickOff', 'Time'), @('Venue', 'Venue'), @('Outcome', 'Outcome'), @('Score', 'Score'), @('Month', 'Month'))
    foreach ($g in $guess) {
        if ($col.ContainsKey($g[0])) { continue }
        $best = -1; $bestShare = 0.5
        for ($c = 0; $c -lt $width; $c++) { if (-not (& $taken $c)) { $s = & $share $c $g[1]; if ($s -gt $bestShare) { $best = $c; $bestShare = $s } } }
        if ($best -ge 0) { $col[$g[0]] = $best }
    }
    if (-not $col.ContainsKey('Opponent')) {
        # The column with the most plain words that's left.
        $best = -1; $most = 0
        for ($c = 0; $c -lt $width; $c++) { if (-not (& $taken $c)) { $t = [int]$kinds[$c].Count['Text']; if ($t -gt $most) { $best = $c; $most = $t } } }
        if ($best -ge 0 -and $most -ge 2) { $col.Opponent = $best }
    }
    $result = @{ Matches = (New-Object System.Collections.ArrayList); Skipped = 0; Columns = $col; Outcome = $col.ContainsKey('Outcome'); NoYear = 0 }
    if (-not $col.ContainsKey('Opponent')) { return $result }
    $month = 0
    foreach ($r in $body) {
        # A month name anywhere in the row (a heading row, or the first match of the month) sets the month.
        for ($c = 0; $c -lt $r.Count; $c++) { $v = & $cell $r $c; if ((Get-CellKind $v) -eq 'Month') { $month = Get-MonthNumber $v } }
        $opp = & $cell $r $col.Opponent
        if (-not $opp -or (Get-CellKind $opp) -ne 'Text' -or $opp -match $script:ImportHeads.Opponent) { continue }
        $dateText = if ($col.ContainsKey('Date')) { & $cell $r $col.Date } else { '' }
        $d = ConvertFrom-DateText $dateText $StartYear $month
        if (-not $d) { $result.Skipped++; continue }
        if ($dateText -notmatch '\d{4}|\d{1,2}[/.-]\d{1,2}[/.-]\d{2}') { $result.NoYear++ }
        if ($d.Month -ne $month -and $dateText -match '[a-z]{3}.* \d{1,2}$|^\d{1,2}$') { $month = $d.Month }
        $m = ConvertTo-Match ([pscustomobject]@{ Opponent = $opp; Date = $d.ToString('yyyy-MM-dd') })
        if ($col.ContainsKey('KickOff')) { $ko = ConvertFrom-KickOff (& $cell $r $col.KickOff); if ($ko) { $m.KickOff = $ko } }
        if ($col.ContainsKey('Venue')) { switch -Regex ((& $cell $r $col.Venue).ToLowerInvariant()) { '^h' { $m.Venue = 'H' } '^a' { $m.Venue = 'A' } '^n' { $m.Venue = 'N' } } }
        if ($col.ContainsKey('Competition')) { $m.Competition = & $cell $r $col.Competition }
        foreach ($k in 'Scorers', 'Notes') { if ($col.ContainsKey($k)) { $m.$k = & $cell $r $col.$k } }
        if ($col.ContainsKey('Attendance')) { $a = Test-WholeNumber (& $cell $r $col.Attendance) 999999; if ("$a" -ne '' -and $null -ne $a -and $a -gt 0) { $m.Attendance = $a } }
        if ($col.ContainsKey('Position')) { $p = Test-WholeNumber (& $cell $r $col.Position) 99; if ("$p" -ne '' -and $null -ne $p -and $p -gt 0) { $m.Position = $p } }
        # The score: '2-1' in one cell, '2 | - | 1' over three, separate For and Against columns, or 'P-P'.
        $a = $null; $b = $null; $note = ''
        if ($col.ContainsKey('Score')) {
            $sc = $col.Score; $s = & $cell $r $sc
            if ($s -match '^\s*(\d+)\s*[-–:]\s*(\d+)\s*(.*)$') { $a = [int]$Matches[1]; $b = [int]$Matches[2]; $note = $Matches[3].Trim(' ()') }
            elseif ($s -match '^\d+$') {
                $n1 = & $cell $r ($sc + 1); $n2 = & $cell $r ($sc + 2)
                if ($n1 -match '^[-–:]$' -and $n2 -match '^\d+$') { $a = [int]$s; $b = [int]$n2 } elseif ($n1 -match '^\d+$') { $a = [int]$s; $b = [int]$n1 }
            } elseif ($s -match '^(p\s*-\s*p|postponed|off|abandoned|a\s*-\s*a)$') { $m.Postponed = $true }
        } elseif ($col.ContainsKey('For') -and $col.ContainsKey('Against')) {
            $x = & $cell $r $col.For; $y = & $cell $r $col.Against
            if ($x -match '^\d+$' -and $y -match '^\d+$') { $a = [int]$x; $b = [int]$y; $Order = 'Ours' }
        }
        $wdl = if ($col.ContainsKey('Outcome')) { switch -Regex ((& $cell $r $col.Outcome).ToLowerInvariant()) { '^w' { 'W' } '^l' { 'L' } '^d' { 'D' } default { '' } } } else { '' }
        if ($null -ne $a) {
            if ($Order -eq 'Home' -and $m.Venue -eq 'A') { $m.For = $b; $m.Against = $a } else { $m.For = $a; $m.Against = $b }
            if ($note) { $m.ScoreNote = $note }
        }
        [void]$result.Matches.Add([pscustomobject]@{ Match = $m; Wdl = $wdl; A = $a; B = $b })
    }
    return $result
}

function Get-ScoreOrderGuess($Parsed) {
    <# With a Won/Lost column: which way round the scores are written ('Ours' or 'Home'), from the rows that say. #>
    $ours = 0; $homeGames = 0
    foreach ($x in $Parsed.Matches) {
        if (-not $x.Wdl -or $null -eq $x.A) { continue }
        $o1 = if ($x.A -gt $x.B) { 'W' } elseif ($x.A -lt $x.B) { 'L' } else { 'D' }
        if ($o1 -eq $x.Wdl) { $ours++ }
        $o2 = if ($x.Match.Venue -eq 'A') { if ($x.B -gt $x.A) { 'W' } elseif ($x.B -lt $x.A) { 'L' } else { 'D' } } else { $o1 }
        if ($o2 -eq $x.Wdl) { $homeGames++ }
    }
    if ($homeGames -gt $ours) { return 'Home' } else { return 'Ours' }
}

$script:ImportXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="980" Height="760" MinWidth="820" MinHeight="560" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,12,22,16">
    <TextBlock x:Name="ImFile" DockPanel.Dock="Top" Foreground="{Soft}" TextTrimming="CharacterEllipsis"/>
    <Grid DockPanel.Dock="Top" Margin="0,6,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="18"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel>
        <StackPanel x:Name="ImSheetRow">
          <TextBlock Text="Sheet" Style="{StaticResource Label}"/>
          <ComboBox x:Name="ImSheet" Margin="0"/>
        </StackPanel>
        <TextBlock Text="Put the matches in" Style="{StaticResource Label}"/>
        <ComboBox x:Name="ImSeason" Margin="0"/>
        <StackPanel x:Name="ImNewRow">
          <Grid Margin="0,2,0,0">
            <Grid.ColumnDefinitions><ColumnDefinition Width="130"/><ColumnDefinition Width="10"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <StackPanel>
              <TextBlock Text="Season" Style="{StaticResource Label}"/>
              <TextBox x:Name="ImName" Height="32" ToolTip="Such as 2004-05: dates written without a year take it from this"/>
            </StackPanel>
            <StackPanel Grid.Column="2">
              <TextBlock Text="Team" Style="{StaticResource Label}"/>
              <TextBox x:Name="ImTeam" Style="{StaticResource ClearBox}"/>
            </StackPanel>
          </Grid>
          <TextBlock Text="League (the competition that counts for the table)" Style="{StaticResource Label}"/>
          <TextBox x:Name="ImLeague" Style="{StaticResource ClearBox}"/>
        </StackPanel>
      </StackPanel>
      <StackPanel Grid.Column="2">
        <TextBlock Text="The scores in this sheet are written" Style="{StaticResource Label}"/>
        <RadioButton x:Name="ImOurs" Content="With our goals first (2-1 is a win)" GroupName="Order" Margin="0,4,0,0"/>
        <RadioButton x:Name="ImHome" Content="With the home team's goals first" GroupName="Order" Margin="0,8,0,0"/>
        <TextBlock x:Name="ImOrderNote" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,8,0,0"/>
        <Border CornerRadius="8" Background="{Band}" Padding="12,9" Margin="0,14,0,0">
          <TextBlock x:Name="ImSummary" TextWrapping="Wrap" LineHeight="20"/>
        </Border>
      </StackPanel>
    </Grid>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnImport" Content="Import" Style="{StaticResource Accent}" MinWidth="100" IsDefault="True"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <Button x:Name="BtnLayout" DockPanel.Dock="Left" Content="CSV layout" Margin="0,0,12,0" ToolTip="How a fixture list or results file should be set out, with an example file"/>
      <TextBlock x:Name="ImMessage" Foreground="{Bad}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
    <TextBlock DockPanel.Dock="Top" Text="What will be imported" Style="{StaticResource Section}"/>
    <ListBox x:Name="ImList" Style="{StaticResource MiniList}" VirtualizingPanel.ScrollUnit="Pixel">
      <ListBox.ItemTemplate><DataTemplate>
        <Grid>
          <Grid.ColumnDefinitions><ColumnDefinition Width="130"/><ColumnDefinition Width="54"/><ColumnDefinition Width="44"/><ColumnDefinition Width="*"/><ColumnDefinition Width="170"/><ColumnDefinition Width="60"/><ColumnDefinition Width="80"/></Grid.ColumnDefinitions>
          <TextBlock Text="{Binding When}"/>
          <TextBlock Grid.Column="1" Text="{Binding Kick}" Foreground="{Soft}"/>
          <TextBlock Grid.Column="2" Text="{Binding Venue}" FontWeight="SemiBold" Foreground="{Accent}"/>
          <TextBlock Grid.Column="3" Text="{Binding Opponent}" TextTrimming="CharacterEllipsis"/>
          <TextBlock Grid.Column="4" Text="{Binding Competition}" Foreground="{Soft}" TextTrimming="CharacterEllipsis"/>
          <TextBlock Grid.Column="5" Text="{Binding Score}" FontWeight="SemiBold"/>
          <TextBlock Grid.Column="6" Text="{Binding Extra}" Foreground="{Soft}" HorizontalAlignment="Right"/>
        </Grid>
      </DataTemplate></ListBox.ItemTemplate>
    </ListBox>
  </DockPanel>
</Window>
'@

function Show-Import {
    <# Pick a CSV or Excel file, see what it holds, and put the matches in this season or a new one. #>
    param([string]$Path)
    $file = $Path
    if (-not $file) {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Import a fixture list'; $dlg.Filter = 'Spreadsheets (CSV, Excel)|*.csv;*.txt;*.xls;*.xlsx;*.xlsm|All files|*.*'
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $file = $dlg.FileName
    }
    Set-Status "Reading $([IO.Path]::GetFileName($file))..."
    [Windows.Input.Mouse]::OverrideCursor = [Windows.Input.Cursors]::Wait
    try {
        $sheets = if ($file -match '\.(xls|xlsx|xlsm)$') { Read-ExcelSheet $file } else { , @(@{ Name = 'CSV'; Rows = (Read-CsvRow $file) }) }
    } catch { [Windows.Input.Mouse]::OverrideCursor = $null; Set-Status "Couldn't read $file." 'Bad'; [void](Show-AppMessage "That file can't be read:`n`n$($_.Exception.Message)"); return }
    finally { [Windows.Input.Mouse]::OverrideCursor = $null }
    $sheets = @($sheets | Where-Object { $_.Rows.Count })
    if (-not $sheets.Count) { [void](Show-AppMessage 'That file is empty.'); Set-Status ''; return }

    $w = New-XamlWindow $script:ImportXaml $script:Window
    $w.Title = 'Import a fixture list'
    $f = @{}
    foreach ($n in 'ImFile', 'ImSheetRow', 'ImSheet', 'ImSeason', 'ImNewRow', 'ImName', 'ImTeam', 'ImLeague', 'ImOurs', 'ImHome', 'ImOrderNote', 'ImSummary', 'ImList', 'ImMessage', 'BtnImport', 'BtnCancel', 'BtnLayout') { $f[$n] = $w.FindName($n) }
    $f.BtnLayout.Add_Click({ Show-CsvLayout 'Fixtures' $w })
    $f.ImFile.Text = $file
    foreach ($s in $sheets) { [void]$f.ImSheet.Items.Add($s.Name) }
    $f.ImSheetRow.Visibility = if ($sheets.Count -gt 1) { 'Visible' } else { 'Collapsed' }
    [void]$f.ImSeason.Items.Add('A new season')
    $list = @($script:Seasons | Sort-Object Name -Descending)
    foreach ($s in $list) { [void]$f.ImSeason.Items.Add("$($s.Name)  ·  $(Get-TeamName $s)") }
    $f.ImTeam.Text = if ($script:Season) { $script:Season.Team } else { '' }
    $f.ImLeague.Text = if ($script:Season) { $script:Season.League } else { '' }
    $st = @{ Parsed = $null; Busy = $true; Guessed = $false; Done = $false; Name = '' }
    $target = { if ($f.ImSeason.SelectedIndex -gt 0) { $list[$f.ImSeason.SelectedIndex - 1] } else { $null } }
    $refresh = {
        if ($st.Busy) { return }
        $f.ImMessage.Text = ''
        $sheet = $sheets[[Math]::Max(0, $f.ImSheet.SelectedIndex)]
        $tg = & $target
        $f.ImNewRow.Visibility = if ($tg) { 'Collapsed' } else { 'Visible' }
        $year = if ($tg) { Get-SeasonStartYear $tg } elseif ($f.ImName.Text -match '(19|20)\d{2}') { [int]$Matches[0] } else { Get-SeasonStartYear $null }
        $order = if ($f.ImHome.IsChecked) { 'Home' } else { 'Ours' }
        $p = ConvertFrom-FixtureRow $sheet.Rows $year $order
        if ($p.Outcome -and -not $st.Guessed) {
            $st.Guessed = $true
            $g = Get-ScoreOrderGuess $p
            $st.Busy = $true; if ($g -eq 'Home') { $f.ImHome.IsChecked = $true } else { $f.ImOurs.IsChecked = $true }; $st.Busy = $false
            if ($g -ne $order) { $p = ConvertFrom-FixtureRow $sheet.Rows $year $g }
        }
        $f.ImOrderNote.Text = if ($p.Outcome) { "Picked for you from the sheet's won and lost column; change it if the results look wrong." } else { 'A win shows as W in the list below: check a few you know.' }
        # A new season named when nothing's been typed: from a year in the sheet's or the file's name
        # ('Fixtures 2003-2004'), or else from the first date (when the dates have years in them).
        if (-not $tg -and -not $f.ImName.Text.Trim() -and $p.Matches.Count) {
            $hint = @($sheet.Name, [IO.Path]::GetFileNameWithoutExtension($file)) | Where-Object { $_ -match '(19|20)\d{2}' } | Select-Object -First 1
            $name = if ($hint -and $hint -match '(19|20)\d{2}') { $y = [int]$Matches[0]; '{0}-{1:00}' -f $y, (($y + 1) % 100) }
                    elseif (-not $p.NoYear) { Get-SeasonNameFor (Get-MatchDate (@($p.Matches | ForEach-Object { $_.Match } | Sort-Object Date)[0])) }
            $have = @($list | Where-Object { $_.Name -eq $name -and $_.Team -eq $f.ImTeam.Text.Trim() })[0]
            if ($have) { $f.ImSeason.SelectedIndex = [array]::IndexOf($list, $have) + 1; return }   # that season is here already: put them in it
            if ($name) { $st.Busy = $true; $f.ImName.Text = $name; $st.Busy = $false; & $refresh; return }
        }
        $st.Parsed = $p
        # A new season's league: the sheet's most used competition (until one is typed).
        if (-not $tg -and -not $st.LeagueTyped) {
            $comps = @($p.Matches | ForEach-Object { $_.Match.Competition } | Where-Object { $_ } | Group-Object | Sort-Object Count -Descending)
            $st.Busy = $true; $f.ImLeague.Text = if ($comps.Count) { $comps[0].Name } elseif ($script:Season) { $script:Season.League } else { '' }; $st.Busy = $false
        }
        $rows = foreach ($x in $p.Matches) {
            $m = $x.Match; $o = Get-Outcome $m
            [pscustomobject]@{ When = (Get-MatchDate $m).ToString('ddd d MMM yyyy', $script:UK); Kick = $m.KickOff; Venue = $m.Venue; Opponent = $m.Opponent
                Competition = $m.Competition; Score = $(if ($m.Postponed) { 'P-P' } elseif ($o) { "$o $(Format-Score $m)" } else { '' })
                Extra = @($(if ("$($m.Attendance)" -ne '') { Format-Number $m.Attendance }), $(if ("$($m.Position)" -ne '') { Format-Ordinal $m.Position })) -join '  ' }
        }
        $f.ImList.ItemsSource = @($rows)
        $played = @($p.Matches | Where-Object { Test-Played $_.Match }).Count
        $named = @($p.Columns.Keys | Where-Object { $_ -ne 'Month' } | ForEach-Object { switch ($_) { 'KickOff' { 'kick-off' } 'Outcome' { 'won/lost' } default { $_.ToLowerInvariant() } } })
        $f.ImSummary.Text = if ($p.Matches.Count) {
            "$(Format-Plural $p.Matches.Count 'match' 'matches') found, $played with a score.$(if ($p.Skipped) { " $(Format-Plural $p.Skipped 'row') skipped (no date that could be read)." })`nColumns used: $($named -join ', ').$(if ($p.NoYear) { "`nSome dates have no year, so they take it from the season ($(if ($tg) { $tg.Name } else { $f.ImName.Text.Trim() })): check it's the right one." })"
        } elseif (-not $p.Columns.ContainsKey('Opponent')) { 'No opponents column found. Give the columns headings in the first row, such as Date, KO, Venue, Opponent, Competition, Score, Att and Position.' }
        else { "No matches with a date that can be read.$(if ($p.Skipped) { " $(Format-Plural $p.Skipped 'row') skipped." })" }
        $f.BtnImport.IsEnabled = [bool]$p.Matches.Count
    }
    $f.ImSheet.Add_SelectionChanged({ $st.Guessed = $false; if (-not $st.Typed) { $st.Busy = $true; $f.ImName.Text = ''; $st.Busy = $false }; & $refresh })
    $f.ImSeason.Add_SelectionChanged({ & $refresh })
    $f.ImName.Add_TextChanged({ if (-not $st.Busy) { $st.Typed = $true }; & $refresh })
    $f.ImLeague.Add_TextChanged({ if (-not $st.Busy) { $st.LeagueTyped = $true } })
    $f.ImOurs.Add_Checked({ & $refresh }); $f.ImHome.Add_Checked({ & $refresh })
    $f.ImOurs.IsChecked = $true
    # Into this season when it has no matches yet; otherwise a new season.
    $f.ImSeason.SelectedIndex = if ($script:Season -and -not $script:Season.Matches.Count) { [array]::IndexOf($list, $script:Season) + 1 } else { 0 }
    # The sheet with the most matches in it to start with.
    $best = 0; $most = -1
    for ($i = 0; $i -lt $sheets.Count; $i++) { $c = (ConvertFrom-FixtureRow $sheets[$i].Rows (Get-SeasonStartYear $null) 'Ours').Matches.Count; if ($c -gt $most) { $best = $i; $most = $c } }
    $f.ImSheet.SelectedIndex = $best
    $st.Busy = $false
    & $refresh
    $f.BtnCancel.Add_Click({ $w.Close() })
    $f.BtnImport.Add_Click({
            $p = $st.Parsed; if (-not $p -or -not $p.Matches.Count) { return }
            $tg = & $target
            if (-not $tg) {
                $name = $f.ImName.Text.Trim()
                if (-not $name) { $f.ImMessage.Text = 'Name the new season, such as 2004-05.'; $f.ImName.Focus() | Out-Null; return }
                if (@($script:Seasons | Where-Object { $_.Name -eq $name -and $_.Team -eq $f.ImTeam.Text.Trim() }).Count) { $f.ImMessage.Text = "There's already a $name season for this team: pick it under Put the matches in."; return }
                $tg = ConvertTo-Season ([pscustomobject]@{ Name = $name; Team = $f.ImTeam.Text.Trim(); League = $f.ImLeague.Text.Trim()
                        Teams = $(if ($script:Season) { $script:Season.Teams }); Up = $(if ($script:Season) { $script:Season.Up }); Down = $(if ($script:Season) { $script:Season.Down }); WinPoints = 3 })
                $script:Seasons.Add($tg)
            }
            # The sheet's league names stand for this season's league when the season has none yet.
            if (-not $tg.League) {
                $comps = @($p.Matches | ForEach-Object { $_.Match.Competition } | Where-Object { $_ } | Group-Object | Sort-Object Count -Descending)
                if ($comps.Count) { $tg.League = $comps[0].Name }
            }
            $added = 0; $updated = 0
            foreach ($x in $p.Matches) {
                $m = $x.Match
                $same = @($tg.Matches | Where-Object { $_.Date -eq $m.Date -and $_.Opponent -eq $m.Opponent })[0]
                if ($same) {
                    foreach ($k in 'KickOff', 'Venue', 'Competition', 'ScoreNote', 'Scorers', 'Notes', 'For', 'Against', 'Attendance', 'Position') { if ("$($m.$k)" -ne '') { $same.$k = $m.$k } }
                    if ($m.Postponed) { $same.Postponed = $true }
                    $updated++
                } else { [void]$tg.Matches.Add($m); $added++ }
            }
            $st.Done = $true; $st.Season = $tg; $st.Message = "Imported into $($tg.Name): $(Format-Plural $added 'match' 'matches') added$(if ($updated) { ", $updated already there brought up to date" })."
            $w.Close()
        })
    [void]$w.ShowDialog()
    if ($st.Done) {
        Save-Seasons
        $script:Season = $st.Season
        Show-Matches
        Set-Status $st.Message 'Good'
    } else { Set-Status '' }
}
#endregion IMPORT

#region TABLE
$script:CsvLayouts = @{
    Fixtures = @'
A fixture list or results file (Import...): one match a row, headings on the first row.

Date,KO,H/A,Opponent,Competition,Score,W/D/L,Att,Position,Scorers,Notes
02/08/2026,15:00,H,Kestrel Park,League Two,2-1,W,"3,412",6,Smith 2,
16/08/2026,15:00,H,Brackley Vale,League Two,P-P,,,,,Waterlogged pitch
23/08/2026,15:00,A,Corrie Bridge,League Two,,,,,,

Only Date and Opponent are needed; leave out any column you don't have, in any order.
- Date: 02/08/2026 (or a day such as Sat 2 under a month row such as August)
- KO: 15:00 or 3pm.  H/A: H, A or N (neutral)
- Score: your team's goals first (2-1); P-P when postponed; empty until it's played. For and Against columns work too.
- W/D/L: optional; when it's there it checks which goals come first.
- Att: the crowd (3412, or "3,412" in quotes).  Position: your league position after the game.
- Other headings that work: Result or FT for Score, Crowd or Attendance for Att, Venue for H/A.
'@
    Table = @'
A league table file (League table, then Import a file...): one team a row, the columns in this order.

As at,06/12/2026
Pos,Team,P,W,D,L,F,A,GD,Pts
1,Kestrel Park,20,14,4,2,38,15,23,46
2,Hollins Athletic,20,13,4,3,33,17,16,43
3,Bury,20,12,5,3,35,18,17,41

- The As at row gives the table's date (or put the date in the As at box).
- The heading row is skipped; it's the order that counts: Pos, Team, P, W, D, L, F, A, GD, Pts.
- Shorter rows work: Pos, Team, P, Pts or Pos, Team, P, GD, Pts. GD is worked out from F and A, and Pts from W and D, when they're missing.
- Pos can be left out: the teams are then put in order by points.
- Your team's name has to match the season's (Bury FC matches Bury) for your row to be picked out.
'@
}

function Show-CsvLayout {
    <# How a CSV file should be laid out, with the example file that comes with the app. #>
    param([ValidateSet('Fixtures', 'Table')][string]$Kind, [Windows.Window]$Owner = $script:Window)
    $name = if ($Kind -eq 'Table') { 'League table example.csv' } else { 'Fixtures and results example.csv' }
    $file = Join-Path (Join-Path $script:ProgramDir 'examples') $name
    $title = if ($Kind -eq 'Table') { 'League table CSV layout' } else { 'Fixtures and results CSV layout' }
    if (Test-Path -LiteralPath $file) {
        if (Show-AppMessage $script:CsvLayouts[$Kind] $title 'Show the example file' 'Close' $Owner) { Start-Process explorer.exe "/select,`"$file`"" }
    } else { [void](Show-AppMessage $script:CsvLayouts[$Kind] $title 'OK' '' $Owner) }
}

# ===========================================================================
# The league table: pasted in, imported or typed. Each season keeps every table saved, by date.
# ===========================================================================
$script:TableCols = @('P', 'W', 'D', 'L', 'F', 'A', 'GD', 'Pts')

function Get-SignedOrBlank($Value) {
    $t = "$Value".Trim() -replace '[\u2212\u2013]', '-'
    if ($t -match '^[+-]?\d{1,4}$') { return [int]$t }
    return ''
}

function ConvertTo-TableRow($o) {
    $r = [pscustomobject][ordered]@{ Pos = Get-NumberOrBlank $o.Pos; Team = "$($o.Team)".Trim() }
    foreach ($c in $script:TableCols) { $r | Add-Member -NotePropertyName $c -NotePropertyValue (Get-SignedOrBlank $o.$c) }
    return $r
}

function ConvertTo-Table($o) {
    $date = if ("$($o.Date)" -match '^\d{4}-\d{2}-\d{2}$') { [string]$o.Date } else { (Get-Today).ToString('yyyy-MM-dd') }
    $rows = @(foreach ($r in @($o.Rows)) { if ($r -and "$($r.Team)".Trim()) { ConvertTo-TableRow $r } })
    return [pscustomobject][ordered]@{ Date = $date; Rows = New-List $rows }
}

function Get-LatestTable($Season) {
    if (-not $Season -or -not $Season.Tables -or -not $Season.Tables.Count) { return $null }
    return @($Season.Tables | Sort-Object Date)[-1]
}

function Get-TeamKey([string]$Name) {
    <# A team name boiled down so 'Bury FC', 'Bury F.C.' and 'bury' all match. #>
    $k = " $($Name.ToLowerInvariant()) " -replace '[\.\x27\u2019]', '' -replace '&', ' and '
    $k = $k -replace '\((c|p|r|q|o|x|y|z)\)', ' ' -replace '\b(afc|fc|cfc|sc|city fc)\b', ' '
    return ($k -replace '[^a-z0-9]+', ' ').Trim()
}

function Test-OurTeam($Season, [string]$Name) {
    $us = Get-TeamKey (Get-TeamName $Season); $them = Get-TeamKey $Name
    return ($us -and $them -and $us -eq $them)
}

function ConvertFrom-TableText {
    <# Reads a league table pasted from a website, a spreadsheet or typed in: one team a line, such as
       '4  Bury  23  16  6  1  32  6  +26  54'. A line such as 'As at 6/12/2026' gives the table's date.
       Returns @{ Rows; Skipped; Notes; AsAt }. #>
    param([string]$Text, [int]$WinPoints = 3, [int]$StartYear)
    $rows = New-Object System.Collections.ArrayList
    $skipped = 0; $notes = New-Object System.Collections.ArrayList; $asAt = $null
    if (-not $StartYear) { $StartYear = Get-SeasonStartYear $script:Season }
    foreach ($raw in ($Text -split "\r?\n")) {
        $line = $raw.Trim()
        if (-not $line) { continue }
        if ($line -match '(?i)^\W*(?:(?:league\s+)?table\s+(?:as\s+at|as\s+of|on|at)|as\s+at|as\s+of|date|updated)\b[\s:,;"-]*(.*)$') {
            $when = ($Matches[1] -replace '[",;\t]+', ' ').Trim()
            if ($when) { $d = ConvertFrom-DateText $when $StartYear 0; if ($d) { $asAt = $d } }
            continue
        }
        $tokens = if ($line.Contains("`t")) { @($line -split "`t") }
                  elseif (($line.Split(',').Count) -ge 4) { @($line -split ',') }
                  else { @($line -split '\s+') }
        $tokens = @($tokens | ForEach-Object { "$_".Trim().Trim('"').Trim() } | Where-Object { $_ -ne '' })
        if (-not $tokens.Count) { continue }
        $isNum = { param($t) ($t -replace '[\u2212\u2013]', '-') -match '^[+-]?\d{1,4}$' }
        $hasNum = @($tokens | Where-Object { & $isNum $_ }).Count
        if (-not $hasNum -and $line -match '(?i)\b(pts|points|pld|played|gd|goal difference|pos|position)\b') { continue }   # the heading row
        $i = 0; $pos = ''
        if ($tokens[0] -match '^(\d{1,2})(\.|st|nd|rd|th)?$') { $pos = [int]$Matches[1]; $i = 1 }
        while ($i -lt $tokens.Count -and $tokens[$i] -match '^[↑↓▲▼=\-]$') { $i++ }   # up/down arrows
        $team = New-Object System.Collections.ArrayList
        while ($i -lt $tokens.Count -and -not (& $isNum $tokens[$i])) { [void]$team.Add($tokens[$i]); $i++ }
        $nums = New-Object System.Collections.ArrayList
        while ($i -lt $tokens.Count -and (& $isNum $tokens[$i])) { [void]$nums.Add((Get-SignedOrBlank $tokens[$i])); $i++ }
        $name = (($team -join ' ') -replace '\s*\((C|P|R|Q|O|X|Y|Z)\)\s*$', '').Trim()
        if (-not $name -or $name -notmatch '[A-Za-z]') { $skipped++; continue }
        $map = switch ($nums.Count) {
            { $_ -ge 8 } { 'P', 'W', 'D', 'L', 'F', 'A', 'GD', 'Pts'; break }
            7 { 'P', 'W', 'D', 'L', 'F', 'A', 'Pts' }
            6 { 'P', 'W', 'D', 'L', 'GD', 'Pts' }
            5 { 'P', 'W', 'D', 'L', 'Pts' }
            4 { 'P', 'W', 'D', 'L' }
            3 { 'P', 'GD', 'Pts' }
            2 { 'P', 'Pts' }
            1 { 'Pts' }
            default { @() }
        }
        $o = @{ Pos = $pos; Team = $name }
        for ($k = 0; $k -lt @($map).Count; $k++) { $o[@($map)[$k]] = $nums[$k] }
        $r = ConvertTo-TableRow ([pscustomobject]$o)
        if ("$($r.GD)" -eq '' -and "$($r.F)" -ne '' -and "$($r.A)" -ne '') { $r.GD = [int]$r.F - [int]$r.A }
        if ("$($r.Pts)" -eq '' -and "$($r.W)" -ne '' -and "$($r.D)" -ne '') { $r.Pts = [int]$r.W * $WinPoints + [int]$r.D }
        if ("$($r.P)" -ne '' -and "$($r.W)" -ne '' -and "$($r.D)" -ne '' -and "$($r.L)" -ne '' -and ([int]$r.W + [int]$r.D + [int]$r.L) -ne [int]$r.P) {
            [void]$notes.Add("$name`: won, drawn and lost don't add up to played.")
        }
        [void]$rows.Add($r)
    }
    # Positions: as given; any missing are filled by points, then goal difference, then goals scored.
    if (@($rows | Where-Object { "$($_.Pos)" -eq '' }).Count) {
        $ordered = if (@($rows | Where-Object { "$($_.Pos)" -ne '' }).Count) { @($rows) }
                   else { @($rows | Sort-Object @{ e = { Get-Int $_.Pts }; Descending = $true }, @{ e = { Get-Int $_.GD }; Descending = $true }, @{ e = { Get-Int $_.F }; Descending = $true }, Team) }
        $n = 0; foreach ($r in $ordered) { $n++; if ("$($r.Pos)" -eq '') { $r.Pos = $n } }
    }
    $rows = @($rows | Sort-Object @{ e = { [int]$_.Pos } }, Team)
    $dupes = @($rows | Group-Object { Get-TeamKey $_.Team } | Where-Object Count -gt 1)
    foreach ($d in $dupes) { [void]$notes.Add("$($d.Group[0].Team) is in the table $($d.Count) times.") }
    return @{ Rows = $rows; Skipped = $skipped; Notes = @($notes); AsAt = $asAt }
}

function ConvertTo-TableText($Rows) {
    <# The table as text to change: columns lined up with at least two spaces between them. #>
    $w = [Math]::Max(18, (@($Rows | ForEach-Object { "$($_.Team)".Length }) + 0 | Measure-Object -Maximum).Maximum)
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add(('{0,3}  {1}  {2,3}  {3,3}  {4,3}  {5,3}  {6,3}  {7,3}  {8,4}  {9,4}' -f 'Pos', 'Team'.PadRight($w), 'P', 'W', 'D', 'L', 'F', 'A', 'GD', 'Pts'))
    foreach ($r in $Rows) {
        $gd = if ("$($r.GD)" -ne '' -and [int]$r.GD -gt 0) { "+$($r.GD)" } else { "$($r.GD)" }
        $cells = @($r.P, $r.W, $r.D, $r.L, $r.F, $r.A) | ForEach-Object { if ("$_" -eq '') { '-' } else { "$_" } }
        if ("$($r.GD)" -eq '') { $gd = '-' }
        $pts = if ("$($r.Pts)" -eq '') { '-' } else { "$($r.Pts)" }
        [void]$lines.Add(('{0,3}  {1}  {2,3}  {3,3}  {4,3}  {5,3}  {6,3}  {7,3}  {8,4}  {9,4}' -f $r.Pos, "$($r.Team)".PadRight($w), $cells[0], $cells[1], $cells[2], $cells[3], $cells[4], $cells[5], $gd, $pts))
    }
    return ($lines -join "`r`n")
}

function Get-TablePlace($Season, [int]$Pos, [int]$Count) {
    <# 'Up', 'Down' or '' for a place in the table, from the season's promotion and relegation places. #>
    $teams = if ($Season.Teams) { $Season.Teams } else { $Count }
    if ($Season.Up -and $Pos -ge 1 -and $Pos -le $Season.Up) { return 'Up' }
    if ($Season.Down -and $teams -and $Pos -gt $teams - $Season.Down -and $Pos -le $teams) { return 'Down' }
    return ''
}

$script:TableXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="860" Height="760" MinWidth="700" MinHeight="560" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,10,22,16">
    <Grid DockPanel.Dock="Top">
      <Grid.ColumnDefinitions><ColumnDefinition Width="170"/><ColumnDefinition Width="16"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel>
        <TextBlock Text="As at" Style="{StaticResource Label}"/>
        <TextBox x:Name="TbDate" Height="32" ToolTip="The date the table is as at, such as 6/12/2026 (a line in the table like As at 6/12/2026 fills it in). Saving on a date already kept replaces that table"/>
      </StackPanel>
      <StackPanel Grid.Column="2">
        <TextBlock Text="Tables kept for this season" Style="{StaticResource Label}"/>
        <DockPanel>
          <Button x:Name="BtnDelete" DockPanel.Dock="Right" Content="Remove this table" Margin="8,0,0,0" ToolTip="Take the table shown off the season"/>
          <ComboBox x:Name="CmbTables" Height="32"/>
        </DockPanel>
      </StackPanel>
    </Grid>
    <TextBlock DockPanel.Dock="Top" x:Name="TbDay" Foreground="{Soft}" FontSize="12" Margin="2,4,0,0"/>
    <TextBlock DockPanel.Dock="Top" Text="The table" Style="{StaticResource Label}" Margin="0,12,0,4"/>
    <WrapPanel DockPanel.Dock="Top" Margin="0,0,0,8">
      <Button x:Name="BtnPaste" Content="Paste a table" Style="{StaticResource Small}" ToolTip="Copy a league table from a website or spreadsheet first, then press this"/>
      <Button x:Name="BtnFile" Content="Import a file..." Style="{StaticResource Small}" ToolTip="A CSV file or an Excel workbook with the table in it"/>
      <Button x:Name="BtnTeams" Content="Start from teams you've played" Style="{StaticResource Small}" ToolTip="Every league team on your fixture list, ready for the numbers"/>
      <Button x:Name="BtnOurs" Content="Fill my row from my results" Style="{StaticResource Small}" ToolTip="Your team's played, won, drawn, lost, goals and points from the league matches in this season"/>
      <Button x:Name="BtnTidy" Content="Tidy up" Style="{StaticResource Small}" ToolTip="Line the columns up, sort by position and fill in any missing positions"/>
      <Button x:Name="BtnLayout" Content="CSV layout" Style="{StaticResource Small}" ToolTip="How a league table file should be set out, with an example file"/>
    </WrapPanel>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="BtnSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90"/>
        <Button x:Name="BtnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="TbMessage" Foreground="{Bad}" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
    <TextBlock DockPanel.Dock="Bottom" x:Name="TbInfo" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="2,8,0,0"/>
    <TextBox x:Name="TbText" AcceptsReturn="True" AcceptsTab="True" TextWrapping="NoWrap" FontFamily="Consolas" FontSize="14"
             VerticalContentAlignment="Top" Padding="8,6" HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Auto"
             ToolTip="One team a line: position, team, played, won, drawn, lost, for, against, goal difference, points"/>
  </DockPanel>
</Window>
'@

function Show-EditTable {
    <# Paste, import or type the league table for the season, and keep it by date. Returns $true when something changed. #>
    $s = $script:Season; if (-not $s) { return $false }
    $w = New-XamlWindow $script:TableXaml $script:Window
    $w.Title = "League table: $(Get-TeamName $s) $($s.Name)"
    $f = @{}
    foreach ($n in 'TbDate', 'TbDay', 'CmbTables', 'BtnDelete', 'BtnPaste', 'BtnFile', 'BtnTeams', 'BtnOurs', 'BtnTidy', 'BtnLayout', 'TbText', 'TbInfo', 'TbMessage', 'BtnSave', 'BtnCancel') { $f[$n] = $w.FindName($n) }
    $state = @{ Changed = $false; Loading = $false }
    $winPts = if ($s.WinPoints) { $s.WinPoints } else { 3 }
    $readDate = {
        $sy = Get-SeasonStartYear $s
        $d = ConvertFrom-DateText $f.TbDate.Text.Trim() $sy 0
        return $d
    }
    $showInfo = {
        $f.TbMessage.Text = ''
        $d = & $readDate
        $f.TbDay.Text = if ($d) { $d.ToString('dddd d MMMM yyyy', $script:UK) } elseif ($f.TbDate.Text.Trim()) { "That date can't be read: try 6/12/2026." } else { '' }
        $p = ConvertFrom-TableText $f.TbText.Text $winPts
        $bits = New-Object System.Collections.ArrayList
        if ($p.Rows.Count) {
            [void]$bits.Add("$(Format-Plural $p.Rows.Count 'team') read.")
            $us = @($p.Rows | Where-Object { Test-OurTeam $s $_.Team })
            if ($us.Count) { [void]$bits.Add("$(Get-TeamName $s) are $(Format-Ordinal $us[0].Pos)$(if ("$($us[0].Pts)" -ne '') { " on $(Format-Plural ([int]$us[0].Pts) 'point')" }).") }
            elseif ($s.Team) { [void]$bits.Add("$($s.Team) isn't in it: check the name matches the one on the season.") }
            if ($s.Teams -and $p.Rows.Count -ne $s.Teams) { [void]$bits.Add("The season says $($s.Teams) teams.") }
        } else { [void]$bits.Add('Paste a table in, import one, or type one team a line, such as: 4  Bury  23  16  6  1  32  6  +26  54') }
        if ($p.Skipped) { [void]$bits.Add("$(Format-Plural $p.Skipped 'line') couldn't be read and will be left out.") }
        foreach ($x in @($p.Notes | Select-Object -First 3)) { [void]$bits.Add($x) }
        $f.TbInfo.Text = $bits -join '  '
    }
    $loadList = {
        param([string]$Pick)
        $state.Loading = $true
        $f.CmbTables.Items.Clear()
        $kept = @($s.Tables | Sort-Object Date -Descending)
        foreach ($t in $kept) { [void]$f.CmbTables.Items.Add("$([datetime]::ParseExact($t.Date, 'yyyy-MM-dd', $script:Inv).ToString('ddd d MMM yyyy', $script:UK))  ($(Format-Plural $t.Rows.Count 'team'))") }
        if (-not $kept.Count) { [void]$f.CmbTables.Items.Add('None yet'); $f.CmbTables.SelectedIndex = 0; $f.CmbTables.IsEnabled = $false; $f.BtnDelete.IsEnabled = $false }
        else {
            $f.CmbTables.IsEnabled = $true; $f.BtnDelete.IsEnabled = $true
            $ix = 0; if ($Pick) { for ($k = 0; $k -lt $kept.Count; $k++) { if ($kept[$k].Date -eq $Pick) { $ix = $k } } }
            $f.CmbTables.SelectedIndex = $ix
        }
        $state.Kept = $kept
        $state.Loading = $false
    }
    $showTable = {
        param($t)
        if ($t) {
            $f.TbDate.Text = [datetime]::ParseExact($t.Date, 'yyyy-MM-dd', $script:Inv).ToString('dd/MM/yyyy', $script:UK)
            $f.TbText.Text = ConvertTo-TableText $t.Rows
        } else {
            $f.TbDate.Text = (Get-Today).ToString('dd/MM/yyyy', $script:UK)
            $f.TbText.Text = ''
        }
        & $showInfo
    }
    & $loadList ''
    & $showTable (Get-LatestTable $s)
    $f.CmbTables.Add_SelectionChanged({ if ($state.Loading -or $f.CmbTables.SelectedIndex -lt 0 -or -not $state.Kept.Count) { return }; & $showTable $state.Kept[$f.CmbTables.SelectedIndex] })
    $f.TbText.Add_TextChanged({ & $showInfo })
    $f.TbDate.Add_TextChanged({ & $showInfo })
    $f.BtnPaste.Add_Click({
            $t = try { [Windows.Clipboard]::GetText() } catch { '' }
            if (-not "$t".Trim()) { $f.TbMessage.Text = 'Nothing to paste: copy the table first (select it on the page or in the spreadsheet, then Ctrl+C).'; return }
            $p = ConvertFrom-TableText $t $winPts
            if ($p.AsAt) { $f.TbDate.Text = $p.AsAt.ToString('dd/MM/yyyy', $script:UK) }
            $f.TbText.Text = $t.Trim()
            $f.TbText.Focus() | Out-Null
        })
    $f.BtnFile.Add_Click({
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Title = 'Import a league table'; $dlg.Filter = 'Spreadsheets (CSV, Excel)|*.csv;*.txt;*.xls;*.xlsx;*.xlsm|All files|*.*'
            if (-not $dlg.ShowDialog($w)) { return }
            try {
                $w.Cursor = 'Wait'
                $sheets = if ($dlg.FileName -match '\.(xls|xlsx|xlsm)$') { @(Read-ExcelSheet $dlg.FileName) } else { , @(@{ Name = 'CSV'; Rows = (Read-CsvRow $dlg.FileName) }) }
                $best = ''; $most = 0
                foreach ($sh in $sheets) {
                    $text = (@($sh.Rows) | ForEach-Object { (@($_) | ForEach-Object { "$_" }) -join "`t" }) -join "`n"
                    $n = (ConvertFrom-TableText $text $winPts).Rows.Count
                    if ($n -gt $most) { $most = $n; $best = $text }
                }
                if (-not $most) { $f.TbMessage.Text = "No table could be read from $([IO.Path]::GetFileName($dlg.FileName))."; return }
                $p = ConvertFrom-TableText $best $winPts
                if ($p.AsAt) { $f.TbDate.Text = $p.AsAt.ToString('dd/MM/yyyy', $script:UK) }
                $f.TbText.Text = ConvertTo-TableText $p.Rows
            } catch { $f.TbMessage.Text = "That file couldn't be read: $($_.Exception.Message)" }
            finally { $w.Cursor = $null }
        })
    $f.BtnTeams.Add_Click({
            $names = @(@(Get-TeamName $s) + @($s.Matches | Where-Object { Test-LeagueMatch $s $_ } | ForEach-Object { $_.Opponent })) | Where-Object { $_ } | Sort-Object -Unique
            $have = @((ConvertFrom-TableText $f.TbText.Text $winPts).Rows)
            $keys = @($have | ForEach-Object { Get-TeamKey $_.Team })
            $rows = @($have) + @(foreach ($n in $names) { if ((Get-TeamKey $n) -notin $keys) { ConvertTo-TableRow ([pscustomobject]@{ Team = $n }) } })
            $k = 0; foreach ($r in $rows) { $k++; if ("$($r.Pos)" -eq '') { $r.Pos = $k } }
            $f.TbText.Text = ConvertTo-TableText $rows
        })
    $f.BtnOurs.Add_Click({
            $d = & $readDate
            $league = @($s.Matches | Where-Object { (Test-LeagueMatch $s $_) -and (-not $d -or (Get-MatchDate $_) -le $d) })
            $rec = Get-Record $s $league
            $rows = @((ConvertFrom-TableText $f.TbText.Text $winPts).Rows)
            $us = @($rows | Where-Object { Test-OurTeam $s $_.Team })
            if (-not $us.Count) { $us = @(ConvertTo-TableRow ([pscustomobject]@{ Team = (Get-TeamName $s); Pos = $(if ($rows.Count) { $rows.Count + 1 } else { 1 }) })); $rows += $us }
            foreach ($c in $script:TableCols) { $us[0].$c = $rec[$c] }
            $f.TbText.Text = ConvertTo-TableText $rows
            $f.TbMessage.Text = ''
        })
    $f.BtnTidy.Add_Click({ $f.TbText.Text = ConvertTo-TableText (ConvertFrom-TableText $f.TbText.Text $winPts).Rows })
    $f.BtnDelete.Add_Click({
            if (-not $state.Kept.Count -or $f.CmbTables.SelectedIndex -lt 0) { return }
            $t = $state.Kept[$f.CmbTables.SelectedIndex]
            $when = [datetime]::ParseExact($t.Date, 'yyyy-MM-dd', $script:Inv).ToString('d MMMM yyyy', $script:UK)
            if (-not (Show-AppMessage "Remove the table for $when?" 'Remove a table' 'Remove' 'Cancel' $w)) { return }
            [void]$s.Tables.Remove($t)
            $state.Changed = $true
            & $loadList ''
            & $showTable (Get-LatestTable $s)
        })
    $f.BtnLayout.Add_Click({ Show-CsvLayout 'Table' $w })
    $f.BtnCancel.Add_Click({ $w.Close() })
    $f.BtnSave.Add_Click({
            $d = & $readDate
            if (-not $d) { $f.TbMessage.Text = 'Put the date of this table, such as 6/12/2026.'; $f.TbDate.Focus() | Out-Null; return }
            $p = ConvertFrom-TableText $f.TbText.Text $winPts
            if ($p.Rows.Count -lt 2) { $f.TbMessage.Text = 'The table needs at least two teams.'; $f.TbText.Focus() | Out-Null; return }
            $key = $d.ToString('yyyy-MM-dd')
            $old = @($s.Tables | Where-Object Date -eq $key)
            foreach ($o in $old) { [void]$s.Tables.Remove($o) }
            [void]$s.Tables.Add((ConvertTo-Table ([pscustomobject]@{ Date = $key; Rows = $p.Rows })))
            $state.Changed = $true
            $w.Close()
        })
    $w.Add_ContentRendered({ $f.TbText.Focus() | Out-Null })
    [void]$w.ShowDialog()
    return $state.Changed
}

function Edit-Table {
    if (-not $script:Season) { return }
    if (Show-EditTable) { Save-Seasons; Show-Side; Set-Status 'League table saved.' 'Good' }
}

function Set-TableGrid($Season) {
    <# The latest league table in the side panel: your team picked out, promotion and relegation places marked. #>
    $ui = $script:UI; $g = $ui.TableGrid
    $g.Children.Clear(); $g.ColumnDefinitions.Clear(); $g.RowDefinitions.Clear()
    $t = Get-LatestTable $Season
    $ui.TableGrid.Visibility = if ($t) { 'Visible' } else { 'Collapsed' }
    if (-not $t) {
        $ui.TxtTable.Text = 'Paste in the league table from a website or spreadsheet, or type it, and it shows here with your team picked out.'
        $ui.BtnTable.Content = 'Add the table...'
        return
    }
    $ui.BtnTable.Content = 'Change the table...'
    $kept = @($Season.Tables).Count
    $ui.TxtTable.Text = "As at $([datetime]::ParseExact($t.Date, 'yyyy-MM-dd', $script:Inv).ToString('ddd d MMM yyyy', $script:UK))$(if ($kept -gt 1) { "  ·  $kept tables kept" })"
    $cols = @('', 'Pos', 'Team', 'P', 'W', 'D', 'L', 'GD', 'Pts')
    foreach ($c in $cols) {
        $cd = New-Object Windows.Controls.ColumnDefinition
        $cd.Width = switch ($c) { '' { New-Object Windows.GridLength 4 } 'Pos' { New-Object Windows.GridLength 34 } 'Team' { New-Object Windows.GridLength 1, 'Star' } default { New-Object Windows.GridLength 36 } }
        $g.ColumnDefinitions.Add($cd)
    }
    $rows = @($t.Rows | Sort-Object @{ e = { [int]$_.Pos } })
    $count = $rows.Count
    for ($r = 0; $r -le $count; $r++) {
        $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $row = if ($r) { $rows[$r - 1] } else { $null }
        $ours = $row -and (Test-OurTeam $Season $row.Team)
        if ($row) {
            $place = Get-TablePlace $Season ([int]$row.Pos) $count
            if ($ours) {
                $bg = New-Object Windows.Controls.Border; $bg.Background = Get-Brush 'Band'; $bg.CornerRadius = 4
                [Windows.Controls.Grid]::SetRow($bg, $r); [Windows.Controls.Grid]::SetColumnSpan($bg, $cols.Count); [void]$g.Children.Add($bg)
            }
            if ($place) {
                $bar = New-Object Windows.Controls.Border; $bar.Background = Get-Brush $(if ($place -eq 'Up') { 'Good' } else { 'Bad' }); $bar.CornerRadius = 2; $bar.Margin = '0,2,0,2'
                $bar.ToolTip = if ($place -eq 'Up') { 'A promotion place' } else { 'A relegation place' }
                [Windows.Controls.Grid]::SetRow($bar, $r); [void]$g.Children.Add($bar)
            }
        }
        for ($c = 1; $c -lt $cols.Count; $c++) {
            $tb = New-Object Windows.Controls.TextBlock
            $tb.Margin = '4,3,4,3'
            if (-not $row) { $tb.Text = $cols[$c]; $tb.Foreground = Get-Brush 'Soft'; $tb.FontSize = 12 }
            else {
                $v = $row.($cols[$c])
                $tb.Text = if ($cols[$c] -eq 'GD' -and "$v" -ne '' -and [int]$v -gt 0) { "+$v" } else { "$v" }
                if ($cols[$c] -eq 'Pos') { $tb.Foreground = Get-Brush 'Soft' }
                if ($cols[$c] -eq 'Team') { $tb.TextTrimming = 'CharacterEllipsis'; $tb.ToolTip = $row.Team }
                if ($cols[$c] -eq 'Pts' -or $ours) { $tb.FontWeight = 'SemiBold' }
            }
            if ($cols[$c] -ne 'Team') { $tb.HorizontalAlignment = 'Center' }
            [Windows.Controls.Grid]::SetRow($tb, $r); [Windows.Controls.Grid]::SetColumn($tb, $c)
            [void]$g.Children.Add($tb)
        }
    }
}

#endregion

#region EXPORT
# ---------------------------------------------------------------------------
#  A spreadsheet, a page to print, a calendar file and backups
# ---------------------------------------------------------------------------
function Get-ExcelText([string]$Value) {
    <# Excel turns 1-2 into a date and 007 into 7: values like those are written as ="..." so they stay as typed. #>
    $v = "$Value"
    if ($v -match '^\s*[-+]?[\d\s./:,–-]+\s*$' -and $v -notmatch '^[1-9]\d{0,14}$' -and $v -notmatch '^\d+\.\d{2}$') { return '="' + $v.Replace('"', '""') + '"' }
    if ($v -match '^[=+\-@]') { return '="' + $v.Replace('"', '""') + '"' }
    return $v
}

function Write-Csv([string]$Path, [string[]]$Head, [object[]]$Rows, [string[]]$AsIs) {
    <# Rows are ordered hashtables in the order of $Head; keys in $AsIs are numbers Excel should read as numbers. #>
    $q = { param($s) '"' + "$s".Replace('"', '""') + '"' }
    $sb = New-Object Text.StringBuilder
    [void]$sb.AppendLine((($Head | ForEach-Object { & $q $_ }) -join ','))
    foreach ($r in $Rows) {
        $cells = foreach ($k in $r.Keys) { if ($AsIs -contains $k) { & $q $r[$k] } else { & $q (Get-ExcelText (("$($r[$k])") -replace "`r?`n", ' ')) } }
        [void]$sb.AppendLine(($cells -join ','))
    }
    [IO.File]::WriteAllText($Path, $sb.ToString(), (New-Object Text.UTF8Encoding $true))
}

function Get-SavePath([string]$Title, [string]$Filter, [string]$Name, [string]$Path) {
    if ($Path) { return $Path }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = $Title; $dlg.Filter = $Filter; $dlg.FileName = ($Name -replace '[\\/:*?"<>|]', '-')
    if ($dlg.ShowDialog($script:Window)) { return $dlg.FileName }
    return $null
}

function Export-SeasonCsv {
    param([string]$Path)   # given: skip the save box
    $s = $script:Season; if (-not $s) { return }
    $file = Get-SavePath 'Save the season as a spreadsheet' 'CSV spreadsheet (opens in Excel)|*.csv' "$(Get-TeamName $s) $($s.Name).csv" $Path
    if (-not $file) { return }
    $rows = foreach ($m in (Get-SortedMatch $s)) {
        $d = Get-MatchDate $m
        [ordered]@{ Date = $d.ToString('dd/MM/yyyy'); Day = $d.ToString('ddd', $script:UK); KO = $m.KickOff; Venue = $m.Venue; Opp = $m.Opponent; Comp = (Get-CompetitionName $s $m)
            Score = $(if ($m.Postponed) { 'P-P' } elseif (Test-Played $m) { "$($m.For)-$($m.Against)" } else { '' }); Res = (Get-Outcome $m); Note = $m.ScoreNote
            Att = "$($m.Attendance)"; Pos = "$($m.Position)"; Scorers = $m.Scorers; Notes = $m.Notes }
    }
    Write-Csv $file @('Date', 'Day', 'KO', 'H/A', 'Opponent', 'Competition', 'Score (us first)', 'W/D/L', 'Score note', 'Attendance', 'Position', 'Scorers', 'Notes') @($rows) @('Att', 'Pos')
    Set-Status "Saved $(Format-Plural @($rows).Count 'match' 'matches') to $file." 'Good'
}

function Export-Calendar {
    <# An .ics file of the fixtures still to play: kick-off time for two hours, or all day when there's no time. #>
    param([string]$Path)
    $s = $script:Season; if (-not $s) { return }
    $file = Get-SavePath 'Save the fixtures as a calendar file' 'Calendar file (.ics)|*.ics' "$(Get-TeamName $s) fixtures.ics" $Path
    if (-not $file) { return }
    $esc = { param($x) "$x".Replace('\', '\\').Replace(';', '\;').Replace(',', '\,') -replace "`r?`n", '\n' }
    $stamp = (Get-Date).ToUniversalTime().ToString("yyyyMMdd'T'HHmmss'Z'")
    $lines = New-Object System.Collections.ArrayList
    foreach ($l in 'BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//jason4bury//Football Season Tracker//EN', 'CALSCALE:GREGORIAN', "X-WR-CALNAME:$(& $esc "$(Get-TeamName $s) fixtures")") { [void]$lines.Add($l) }
    $n = 0
    foreach ($m in (Get-SortedMatch $s)) {
        $d = Get-MatchDate $m
        if ($d -lt (Get-Today) -or (Test-Played $m) -or $m.Postponed) { continue }
        [void]$lines.Add('BEGIN:VEVENT'); [void]$lines.Add("UID:$($m.Id)@football-season-tracker"); [void]$lines.Add("DTSTAMP:$stamp")
        if ($m.KickOff) {
            $st = $d.Add([TimeSpan]::Parse($m.KickOff))
            [void]$lines.Add("DTSTART:$($st.ToString("yyyyMMdd'T'HHmmss"))"); [void]$lines.Add("DTEND:$($st.AddHours(2).ToString("yyyyMMdd'T'HHmmss"))")
        } else { [void]$lines.Add("DTSTART;VALUE=DATE:$($d.ToString('yyyyMMdd'))"); [void]$lines.Add("DTEND;VALUE=DATE:$($d.AddDays(1).ToString('yyyyMMdd'))") }
        [void]$lines.Add("SUMMARY:$(& $esc (Get-MatchLine $s $m))")
        [void]$lines.Add("DESCRIPTION:$(& $esc "$(Get-CompetitionName $s $m)$(if ($m.Venue) { ", $((Get-VenueWord $m.Venue).ToLowerInvariant())" })")")
        [void]$lines.Add('END:VEVENT'); $n++
    }
    [void]$lines.Add('END:VCALENDAR')
    [IO.File]::WriteAllText($file, (($lines -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding $false))
    Set-Status "Saved $(Format-Plural $n 'fixture') to $file. Open it with your calendar to add them." 'Good'
}

function ConvertTo-HtmlText([string]$Text) { return [Net.WebUtility]::HtmlEncode("$Text") }

function Get-PositionSvg($Season, [int]$Width, [int]$Height, [string]$Line, [string]$Ink, [string]$Soft, [string]$Grid) {
    <# The league position chart as SVG for the printed page (1st at the top). #>
    $pts = @(Get-PositionPoint $Season)
    if ($pts.Count -lt 1) { return '' }
    $max = Get-PositionBottom $Season $pts
    $l = 34; $r = 12; $t = 10; $b = 22
    $x = { param($i) $l + $(if ($pts.Count -gt 1) { ($Width - $l - $r) * $i / ($pts.Count - 1) } else { ($Width - $l - $r) / 2 }) }
    $y = { param($p) $t + ($Height - $t - $b) * ($p - 1) / [Math]::Max(1, $max - 1) }
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append("<svg xmlns='http://www.w3.org/2000/svg' width='$Width' height='$Height' viewBox='0 0 $Width $Height' font-family='Segoe UI, sans-serif' font-size='11'>")
    if ($Season.Up) { [void]$sb.Append("<rect x='$l' y='$t' width='$($Width - $l - $r)' height='$([Math]::Round((& $y ($Season.Up + 0.5)) - $t, 1))' fill='#2E9E5B' opacity='0.12'/>") }
    if ($Season.Down -and $Season.Teams) { $yy = & $y ($Season.Teams - $Season.Down + 0.5); [void]$sb.Append("<rect x='$l' y='$([Math]::Round($yy, 1))' width='$($Width - $l - $r)' height='$([Math]::Round($Height - $b - $yy, 1))' fill='#C0392B' opacity='0.12'/>") }
    foreach ($p in (Get-PositionTick $max)) { $yy = [Math]::Round((& $y $p), 1); [void]$sb.Append("<line x1='$l' x2='$($Width - $r)' y1='$yy' y2='$yy' stroke='$Grid'/><text x='$($l - 6)' y='$($yy + 4)' text-anchor='end' fill='$Soft'>$p</text>") }
    $poly = @(for ($i = 0; $i -lt $pts.Count; $i++) { '{0},{1}' -f [Math]::Round((& $x $i), 1), [Math]::Round((& $y $pts[$i].Position), 1) }) -join ' '
    [void]$sb.Append("<polyline points='$poly' fill='none' stroke='$Line' stroke-width='2.5' stroke-linejoin='round'/>")
    for ($i = 0; $i -lt $pts.Count; $i++) { [void]$sb.Append("<circle cx='$([Math]::Round((& $x $i), 1))' cy='$([Math]::Round((& $y $pts[$i].Position), 1))' r='3' fill='$Line'><title>$(ConvertTo-HtmlText "$((Get-MatchDate $pts[$i]).ToString('d MMM', $script:UK)) v $($pts[$i].Opponent): $(Format-Ordinal $pts[$i].Position)")</title></circle>") }
    [void]$sb.Append("<text x='$l' y='$($Height - 6)' fill='$Soft'>$(ConvertTo-HtmlText (Get-MatchDate $pts[0]).ToString('d MMM', $script:UK))</text>")
    if ($pts.Count -gt 1) { [void]$sb.Append("<text x='$($Width - $r)' y='$($Height - 6)' text-anchor='end' fill='$Soft'>$(ConvertTo-HtmlText (Get-MatchDate $pts[-1]).ToString('d MMM', $script:UK))</text>") }
    [void]$sb.Append('</svg>')
    return $sb.ToString()
}

function Export-SeasonPage {
    <# The season as a web page to read or print: the record, the chart, every match, crowds and scorers. #>
    param([string]$Path, [switch]$NoOpen)
    $s = $script:Season; if (-not $s) { return }
    $file = Get-SavePath 'Save the season as a page to print' 'Web page (opens in your browser)|*.html' "$(Get-TeamName $s) $($s.Name).html" $Path
    if (-not $file) { return }
    $h = { param($x) ConvertTo-HtmlText $x }
    $acc = $script:AccentColour
    $all = Get-SortedMatch $s
    $league = @($all | Where-Object { Test-LeagueMatch $s $_ })
    $rec = Get-Record $s $league
    $sb = New-Object Text.StringBuilder
    [void]$sb.Append(@"
<!DOCTYPE html><html lang="en-GB"><head><meta charset="utf-8"><title>$(& $h "$(Get-TeamName $s) $($s.Name)")</title>
<style>
body{font-family:'Segoe UI',Arial,sans-serif;color:#1b1f27;margin:28px auto;max-width:980px;padding:0 18px;font-size:14px}
h1{margin:0;font-size:26px}h2{color:$acc;font-size:16px;margin:26px 0 8px;border-bottom:2px solid $acc;padding-bottom:4px}
.sub{color:#5a6170;margin-top:4px}table{border-collapse:collapse;width:100%}th,td{padding:5px 8px;border-bottom:1px solid #e2e5eb;text-align:left;vertical-align:top}
th{font-size:12px;color:#5a6170;font-weight:600}td.n,th.n{text-align:right}.W{color:#1e8a57;font-weight:700}.L{color:#b3261e;font-weight:700}.D{color:#9a5b00;font-weight:700}
.rec td{font-size:15px}.cols{display:flex;gap:28px;flex-wrap:wrap}.cols>div{flex:1;min-width:280px}.foot{color:#8a90a2;font-size:12px;margin-top:30px}
@media print{body{margin:0}h2{break-after:avoid}tr{break-inside:avoid}}
</style></head><body>
<h1>$(& $h (Get-TeamName $s))</h1><div class="sub">$(& $h "$($s.Name)$(if ($s.League) { "  ·  $($s.League)" })")</div>
"@)
    [void]$sb.Append("<h2>League record</h2><table class='rec'><tr><th></th><th class='n'>P</th><th class='n'>W</th><th class='n'>D</th><th class='n'>L</th><th class='n'>F</th><th class='n'>A</th><th class='n'>GD</th><th class='n'>Pts</th></tr>")
    foreach ($row in @(@('All', $league), @('Home', @($league | Where-Object Venue -eq 'H')), @('Away', @($league | Where-Object Venue -eq 'A')))) {
        $r = Get-Record $s $row[1]
        [void]$sb.Append("<tr><td>$($row[0])</td><td class='n'>$($r.P)</td><td class='n'>$($r.W)</td><td class='n'>$($r.D)</td><td class='n'>$($r.L)</td><td class='n'>$($r.F)</td><td class='n'>$($r.A)</td><td class='n'>$(if ($r.GD -gt 0) { '+' })$($r.GD)</td><td class='n'><b>$($r.Pts)</b></td></tr>")
    }
    [void]$sb.Append('</table>')
    $pos = @(Get-PositionPoint $s)
    if ($pos.Count) {
        [void]$sb.Append("<h2>League position</h2><p>$(& $h (Get-PositionLine $s $rec))</p>")
        [void]$sb.Append((Get-PositionSvg $s 940 230 $acc '#1b1f27' '#5a6170' '#e2e5eb'))
    }
    $tbl = Get-LatestTable $s
    if ($tbl) {
        [void]$sb.Append("<h2>League table as at $([datetime]::ParseExact($tbl.Date, 'yyyy-MM-dd', $script:Inv).ToString('d MMMM yyyy', $script:UK))</h2><table><tr><th class='n'>Pos</th><th>Team</th><th class='n'>P</th><th class='n'>W</th><th class='n'>D</th><th class='n'>L</th><th class='n'>F</th><th class='n'>A</th><th class='n'>GD</th><th class='n'>Pts</th></tr>")
        $trs = @($tbl.Rows | Sort-Object @{ e = { [int]$_.Pos } })
        foreach ($r in $trs) {
            $place = Get-TablePlace $s ([int]$r.Pos) $trs.Count
            $style = @($(if (Test-OurTeam $s $r.Team) { 'font-weight:700;background:#eef1f7' }), $(if ($place -eq 'Up') { 'box-shadow:inset 4px 0 #1e8a57' } elseif ($place -eq 'Down') { 'box-shadow:inset 4px 0 #b3261e' })) | Where-Object { $_ }
            $gd = if ("$($r.GD)" -ne '' -and [int]$r.GD -gt 0) { "+$($r.GD)" } else { "$($r.GD)" }
            [void]$sb.Append("<tr style='$($style -join ';')'><td class='n'>$($r.Pos)</td><td>$(& $h $r.Team)</td><td class='n'>$($r.P)</td><td class='n'>$($r.W)</td><td class='n'>$($r.D)</td><td class='n'>$($r.L)</td><td class='n'>$($r.F)</td><td class='n'>$($r.A)</td><td class='n'>$gd</td><td class='n'><b>$($r.Pts)</b></td></tr>")
        }
        [void]$sb.Append('</table>')
    }
    [void]$sb.Append("<h2>Matches</h2><table><tr><th>Date</th><th>KO</th><th></th><th>Opponents</th><th>Competition</th><th>Score</th><th class='n'>Crowd</th><th class='n'>Pos</th><th>Scorers</th></tr>")
    foreach ($m in $all) {
        $o = Get-Outcome $m
        $score = if ($m.Postponed) { 'P-P' } elseif ($o) { "<span class='$o'>$o</span> $(Format-Score $m)" } else { '' }
        if ($m.ScoreNote) { $score += " <small>($(& $h $m.ScoreNote))</small>" }
        [void]$sb.Append("<tr><td>$((Get-MatchDate $m).ToString('ddd d MMM yyyy', $script:UK))</td><td>$($m.KickOff)</td><td>$($m.Venue)</td><td>$(& $h $m.Opponent)</td><td>$(& $h (Get-CompetitionName $s $m))</td><td>$score</td><td class='n'>$(Format-Number $m.Attendance)</td><td class='n'>$(if ("$($m.Position)" -ne '') { Format-Ordinal $m.Position })</td><td>$(& $h $m.Scorers)</td></tr>")
    }
    [void]$sb.Append('</table><div class="cols"><div>')
    [void]$sb.Append("<h2>Crowds</h2><p>$((@(Get-CrowdLine $s) | ForEach-Object { & $h $_ }) -join '<br>')</p>")
    [void]$sb.Append("<h2>Records</h2><p>$((@(Get-RecordLine $s) | ForEach-Object { & $h $_ }) -join '<br>')</p></div><div>")
    $sc = @(Get-ScorerTotal $all | Select-Object -First 15)
    if ($sc.Count) {
        [void]$sb.Append("<h2>Top scorers</h2><table><tr><th>Player</th><th class='n'>Goals</th></tr>")
        foreach ($x in $sc) { [void]$sb.Append("<tr><td>$(& $h $x.Name)</td><td class='n'>$($x.Goals)</td></tr>") }
        [void]$sb.Append('</table>')
    }
    [void]$sb.Append("<h2>Competitions</h2><p>$((@(Get-CompetitionLine $s) | ForEach-Object { & $h $_ }) -join '<br>')</p>")
    [void]$sb.Append("</div></div><div class='foot'>Made with Football Season Tracker on $((Get-Today).ToString('d MMMM yyyy', $script:UK)).</div></body></html>")
    [IO.File]::WriteAllText($file, $sb.ToString(), (New-Object Text.UTF8Encoding $false))
    Set-Status "Saved the season page to $file." 'Good'
    if (-not $NoOpen) { try { Start-Process $file } catch { Set-Status "Saved to $file, but it couldn't be opened." 'Warn' } }
}

function New-BackupZip([string]$Path) {
    Save-Seasons
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
    $zip = [IO.Compression.ZipFile]::Open($Path, 'Create')
    try {
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $script:SeasonsPath, 'seasons.json')
        if (Test-Path -LiteralPath $script:SettingsPath) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $script:SettingsPath, 'settings.json') }
    } finally { $zip.Dispose() }
}

function Save-Backup {
    param([string]$Path)
    $file = Get-SavePath 'Save a backup' 'Backup (zip)|*.zip' "$script:AppName backup $((Get-Today).ToString('yyyy-MM-dd')).zip" $Path
    if (-not $file) { return }
    New-BackupZip $file
    Set-Status "Backup saved: $file ($(Format-Plural $script:Seasons.Count 'season'))." 'Good'
}

function Restore-Backup {
    param([string]$Path, [switch]$Yes)   # given: skip the open box (and, with -Yes, the question)
    $file = $Path
    if (-not $file) {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Title = 'Restore a backup'; $dlg.Filter = 'Backup (zip)|*.zip'
        if (-not $dlg.ShowDialog($script:Window)) { return }
        $file = $dlg.FileName
    }
    $zip = $null
    try {
        $zip = [IO.Compression.ZipFile]::OpenRead($file)
        $entry = $zip.GetEntry('seasons.json')
        if (-not $entry) { [void](Show-AppMessage "That zip isn't a $script:AppName backup (it has no seasons.json)." 'Restore'); return }
        $sr = New-Object IO.StreamReader $entry.Open(); $json = $sr.ReadToEnd(); $sr.Close()
        $count = @(@($json | ConvertFrom-Json) | ForEach-Object { $_ } | Where-Object { $_.Name }).Count
        if (-not $Yes -and -not (Show-AppMessage "Put back the $(Format-Plural $count 'season') in this backup? What you have now ($(Format-Plural $script:Seasons.Count 'season')) is replaced, but it's saved first in the Backups folder, just in case." 'Restore' 'Restore' 'Cancel')) { return }
        if (-not (Test-Path -LiteralPath $script:BackupsDir)) { New-Item -ItemType Directory -Path $script:BackupsDir -Force | Out-Null }
        $before = Join-Path $script:BackupsDir "Before restore $((Get-Date).ToString('yyyy-MM-dd HHmmss')).zip"
        New-BackupZip $before
        [IO.File]::WriteAllText($script:SeasonsPath, $json, (New-Object Text.UTF8Encoding $false))
    } finally { if ($zip) { $zip.Dispose() } }
    Read-Seasons
    $script:Season = $null
    Show-Matches
    Set-Status "Restored $(Format-Plural $script:Seasons.Count 'season'). What you had before is in $before." 'Good'
}
#endregion EXPORT

#region STATS
# ---------------------------------------------------------------------------
#  What the side panel and the printed page say about a season
# ---------------------------------------------------------------------------
function Get-PositionPoint($Season) {
    <# League matches with a position after them, in date order. #>
    return @(Get-SortedMatch $Season | Where-Object { "$($_.Position)" -ne '' -and (Test-LeagueMatch $Season $_) })
}
function Get-PositionBottom($Season, $Points) {
    $worst = 1; foreach ($p in @($Points)) { if ($p.Position -gt $worst) { $worst = $p.Position } }
    if ($Season.Teams -ge $worst) { return [Math]::Max(2, $Season.Teams) }
    return [Math]::Max(2, $worst)
}
function Get-PositionTick([int]$Bottom) {
    <# The positions labelled down the chart's side: 1st, the bottom and a few between. #>
    $step = if ($Bottom -le 8) { 1 } elseif ($Bottom -le 16) { 3 } elseif ($Bottom -le 30) { 5 } else { 10 }
    $t = New-Object System.Collections.ArrayList
    [void]$t.Add(1)
    for ($p = $step; $p -lt $Bottom; $p += $step) { if ($p -gt 1 -and $Bottom - $p -ge [Math]::Max(1, $step / 2)) { [void]$t.Add($p) } }
    [void]$t.Add($Bottom)
    return , $t
}
function Get-PositionLine($Season, $Record) {
    <# '5th of 24 after 20 games, 34 points (highest 2nd, lowest 11th)'. #>
    $pts = @(Get-PositionPoint $Season)
    if (-not $pts.Count) { return '' }
    $now = $pts[-1].Position
    $of = if ($Season.Teams) { " of $($Season.Teams)" } else { '' }
    $t = "$(Format-Ordinal $now)$of after $(Format-Plural $Record.P 'game'), $(Format-Plural $Record.Pts 'point')"
    if ($pts.Count -gt 1) {
        $hi = ($pts | Measure-Object Position -Minimum).Minimum; $lo = ($pts | Measure-Object Position -Maximum).Maximum
        $t += " (highest $(Format-Ordinal $hi), lowest $(Format-Ordinal $lo))"
    }
    if ($Season.Up -and $now -le $Season.Up) { $t += '. In the promotion places.' }
    elseif ($Season.Down -and $Season.Teams -and $now -gt $Season.Teams - $Season.Down) { $t += '. In the relegation places.' }
    return $t
}
function Get-CrowdLine($Season) {
    $all = Get-SortedMatch $Season
    $homeGames = @($all | Where-Object { $_.Venue -eq 'H' -and "$($_.Attendance)" -ne '' })
    $away = @($all | Where-Object { $_.Venue -eq 'A' -and "$($_.Attendance)" -ne '' })
    $lines = New-Object System.Collections.ArrayList
    if ($homeGames.Count) {
        $sum = ($homeGames | Measure-Object Attendance -Sum).Sum
        $hi = @($homeGames | Sort-Object Attendance -Descending)[0]; $lo = @($homeGames | Sort-Object Attendance)[0]
        [void]$lines.Add("Home average: $(Format-Number ([Math]::Round($sum / $homeGames.Count))) from $(Format-Plural $homeGames.Count 'game'), $(Format-Number $sum) in all")
        [void]$lines.Add("Biggest home crowd: $(Format-Number $hi.Attendance) v $($hi.Opponent), $((Get-MatchDate $hi).ToString('d MMM yyyy', $script:UK))")
        if ($homeGames.Count -gt 1) { [void]$lines.Add("Smallest home crowd: $(Format-Number $lo.Attendance) v $($lo.Opponent), $((Get-MatchDate $lo).ToString('d MMM yyyy', $script:UK))") }
    }
    if ($away.Count) {
        $sum = ($away | Measure-Object Attendance -Sum).Sum
        $hi = @($away | Sort-Object Attendance -Descending)[0]
        [void]$lines.Add("Away average: $(Format-Number ([Math]::Round($sum / $away.Count))) (biggest $(Format-Number $hi.Attendance) at $($hi.Opponent))")
    }
    if (-not $lines.Count) { [void]$lines.Add('No crowds yet. Put the attendance in a match to see averages here.') }
    return , $lines
}
function Get-RecordLine($Season) {
    <# Biggest win, heaviest defeat, longest runs, most goals in a game. #>
    $played = @(Get-SortedMatch $Season | Where-Object { Test-Played $_ })
    $lines = New-Object System.Collections.ArrayList
    if (-not $played.Count) { [void]$lines.Add('Records show here once there are results.'); return , $lines }
    $desc = { param($m) "$(Format-Score $m) $(if ($m.Venue -eq 'A') { 'at' } else { 'v' }) $($m.Opponent), $((Get-MatchDate $m).ToString('d MMM yyyy', $script:UK))" }
    $wins = @($played | Where-Object { (Get-Outcome $_) -eq 'W' } | Sort-Object @{ Expression = { $_.For - $_.Against }; Descending = $true }, @{ Expression = 'For'; Descending = $true })
    $losses = @($played | Where-Object { (Get-Outcome $_) -eq 'L' } | Sort-Object @{ Expression = { $_.Against - $_.For }; Descending = $true }, @{ Expression = 'Against'; Descending = $true })
    if ($wins.Count) { [void]$lines.Add("Biggest win: $(& $desc $wins[0])") }
    if ($losses.Count) { [void]$lines.Add("Heaviest defeat: $(& $desc $losses[0])") }
    $runs = @{ W = 0; U = 0; NW = 0 }; $cur = @{ W = 0; U = 0; NW = 0 }
    foreach ($m in $played) {
        $o = Get-Outcome $m
        $cur.W = if ($o -eq 'W') { $cur.W + 1 } else { 0 }
        $cur.U = if ($o -ne 'L') { $cur.U + 1 } else { 0 }
        $cur.NW = if ($o -ne 'W') { $cur.NW + 1 } else { 0 }
        foreach ($k in 'W', 'U', 'NW') { if ($cur[$k] -gt $runs[$k]) { $runs[$k] = $cur[$k] } }
    }
    if ($runs.W -gt 1) { [void]$lines.Add("Most wins in a row: $($runs.W)") }
    if ($runs.U -gt 1) { [void]$lines.Add("Longest unbeaten run: $(Format-Plural $runs.U 'game')") }
    if ($runs.NW -gt 2) { [void]$lines.Add("Longest run without a win: $(Format-Plural $runs.NW 'game')") }
    $clean = @($played | Where-Object { $_.Against -eq 0 }).Count
    if ($clean) { [void]$lines.Add("Clean sheets: $clean") }
    return , $lines
}
function Get-CompetitionLine($Season) {
    $lines = New-Object System.Collections.ArrayList
    $groups = @(Get-SortedMatch $Season | Group-Object { Get-CompetitionName $Season $_ })
    foreach ($g in ($groups | Sort-Object @{ Expression = { $_.Name -ne $(if ($Season.League) { $Season.League } else { 'League' }) } }, Name)) {
        $r = Get-Record $Season $g.Group
        $left = @($g.Group | Where-Object { -not (Test-Played $_) -and -not $_.Postponed }).Count
        $t = "$($g.Name): "
        $t += if ($r.P) { "played $($r.P), won $($r.W), drew $($r.D), lost $($r.L), goals $($r.F)-$($r.A)" } else { 'not started' }
        if ($left) { $t += ", $left to play" }
        # A cup run: how far they got, from the last match's note or result.
        [void]$lines.Add($t)
    }
    if (-not $lines.Count) { [void]$lines.Add('No matches yet.') }
    return , $lines
}
#endregion STATS

#region SCREEN
# ---------------------------------------------------------------------------
#  Main window
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1560" Height="880" MinWidth="1060" MinHeight="640" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <DataTemplate x:Key="RowTemplate">
      <DockPanel>
        <Border DockPanel.Dock="Left" Width="52" Height="52" CornerRadius="8" Background="{Band}" Margin="0,0,14,0">
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="{Binding DayName}" FontSize="11" Foreground="{Soft}" HorizontalAlignment="Center"/>
            <TextBlock Text="{Binding DayNum}" FontSize="18" FontWeight="SemiBold" Foreground="{Accent}" HorizontalAlignment="Center" Margin="0,-3,0,-3"/>
            <TextBlock Text="{Binding MonthName}" FontSize="11" Foreground="{Soft}" HorizontalAlignment="Center"/>
          </StackPanel>
        </Border>
        <StackPanel DockPanel.Dock="Right" VerticalAlignment="Center" Margin="12,0,6,0" MinWidth="150">
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
            <Border Visibility="{Binding ResultShow}" Background="{Binding ResultBrush}" CornerRadius="4" Width="24" Height="22" Margin="0,0,8,0" VerticalAlignment="Center">
              <TextBlock Text="{Binding Result}" Foreground="{AccentInk}" FontWeight="Bold" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <TextBlock Text="{Binding ScoreText}" FontSize="{Binding ScoreSize}" FontWeight="SemiBold" Foreground="{Binding ScoreBrush}" VerticalAlignment="Center"/>
          </StackPanel>
          <TextBlock Text="{Binding Extra}" Foreground="{Binding ExtraBrush}" HorizontalAlignment="Right" FontSize="12" Margin="0,3,0,0"/>
        </StackPanel>
        <StackPanel VerticalAlignment="Center">
          <StackPanel Orientation="Horizontal">
            <Border Visibility="{Binding VenueShow}" BorderBrush="{Binding VenueBrush}" BorderThickness="1.5" CornerRadius="9" Padding="7,0,7,1" Margin="0,0,8,0" VerticalAlignment="Center">
              <TextBlock Text="{Binding VenueText}" Foreground="{Binding VenueBrush}" FontSize="11" FontWeight="SemiBold"/>
            </Border>
            <TextBlock Text="{Binding Opponent}" FontWeight="SemiBold" FontSize="15" TextTrimming="CharacterEllipsis"/>
          </StackPanel>
          <TextBlock Text="{Binding Info}" Foreground="{Soft}" FontSize="12" TextTrimming="CharacterEllipsis" Margin="0,4,0,0"/>
        </StackPanel>
      </DockPanel>
    </DataTemplate>
  </Window.Resources>
  <DockPanel x:Name="Root" Background="{Page}">
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <TextBlock Text="Season" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,0,8,0"/>
          <ComboBox x:Name="CmbSeason" Width="230" Margin="0,0,8,0"/>
          <Button x:Name="BtnSeason" Content="Season..." ToolTip="A new season, or change or remove this one"/>
          <Button x:Name="BtnImport" Content="Import..." ToolTip="A fixture list from a spreadsheet (CSV or Excel)"/>
          <Button x:Name="BtnExport" Content="Export..." ToolTip="A spreadsheet, a page to print or a calendar file of the fixtures"/>
          <Button x:Name="BtnBackup" Content="Backup..." ToolTip="Save or restore everything"/>
          <Button x:Name="BtnAdd" Style="{StaticResource Accent}" Margin="0" ToolTip="Ctrl+N">
            <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE710;" FontFamily="Segoe MDL2 Assets" VerticalAlignment="Center" Margin="0,0,8,0"/><TextBlock Text="Add match"/></StackPanel>
          </Button>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="34" Height="34" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Football Season Tracker" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtSummary" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,10">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextWrapping="Wrap" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>
    <Grid Margin="16,14,16,14">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="500"/></Grid.ColumnDefinitions>

      <!-- The matches -->
      <DockPanel>
        <Border x:Name="NextPanel" DockPanel.Dock="Top" Style="{StaticResource Card}" Padding="14,10" Margin="0,0,0,10" Visibility="Collapsed" BorderBrush="{Accent}">
          <DockPanel>
            <TextBlock DockPanel.Dock="Left" Text="&#xE7C1;" FontFamily="Segoe MDL2 Assets" FontSize="20" Foreground="{Accent}" VerticalAlignment="Center" Margin="0,0,12,0"/>
            <TextBlock x:Name="TxtNext" TextWrapping="Wrap" VerticalAlignment="Center" LineHeight="20"/>
          </DockPanel>
        </Border>
        <ListBox x:Name="LstTabs" DockPanel.Dock="Top" BorderThickness="0" Background="Transparent" Margin="0,0,0,8" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
          <ListBox.ItemContainerStyle>
            <Style TargetType="ListBoxItem">
              <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="FontSize" Value="15"/>
              <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
                <Border x:Name="P" Background="Transparent" CornerRadius="6" Padding="10,5,10,3" Margin="0,0,6,4">
                  <StackPanel>
                    <ContentPresenter Margin="0,0,0,4"/>
                    <Border x:Name="U" Height="3" CornerRadius="2" Background="Transparent"/>
                  </StackPanel>
                </Border>
                <ControlTemplate.Triggers>
                  <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="P" Property="Background" Value="{Hover}"/></Trigger>
                  <Trigger Property="IsSelected" Value="True"><Setter Property="FontWeight" Value="SemiBold"/><Setter TargetName="U" Property="Background" Value="{Accent}"/><Setter TargetName="P" Property="Background" Value="{Card}"/></Trigger>
                </ControlTemplate.Triggers>
              </ControlTemplate></Setter.Value></Setter>
            </Style>
          </ListBox.ItemContainerStyle>
          <ListBox.ItemTemplate><DataTemplate>
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="{Binding Name}"/>
              <TextBlock Text="{Binding Count}" FontSize="12" FontWeight="Normal" Foreground="{Ink}" Opacity="0.7" VerticalAlignment="Center" Margin="6,1,0,0"/>
            </StackPanel>
          </DataTemplate></ListBox.ItemTemplate>
        </ListBox>
        <DockPanel DockPanel.Dock="Top" Margin="0,0,0,10">
          <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
            <TextBlock Text="Competition" Foreground="{Soft}" VerticalAlignment="Center" Margin="12,0,8,0"/>
            <ComboBox x:Name="CmbComp" Width="190" Margin="0"/>
          </StackPanel>
          <Button x:Name="BtnClearFind" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" VerticalAlignment="Center" IsEnabled="False" ToolTip="Empty the find box"/>
          <Grid>
            <TextBox x:Name="TxtFind" Height="32" ToolTip="Show only matches with these words (opponents, competition, scorers and notes)"/>
            <StackPanel x:Name="TxtFindHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
              <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
              <TextBlock Text="Find" Foreground="{Soft}" VerticalAlignment="Center"/>
            </StackPanel>
          </Grid>
        </DockPanel>
        <Border Style="{StaticResource Card}" Padding="8">
          <Grid>
            <StackPanel x:Name="EmptyPanel" Margin="12,10" Visibility="Collapsed">
              <TextBlock x:Name="TxtEmpty" Foreground="{Soft}" TextWrapping="Wrap" LineHeight="21"/>
              <StackPanel x:Name="EmptyButtons" Orientation="Horizontal" Margin="0,14,0,0">
                <Button x:Name="BtnEmptyNew" Content="Start a season" Style="{StaticResource Accent}"/>
                <Button x:Name="BtnEmptyAdd" Content="Add a match"/>
                <Button x:Name="BtnEmptyImport" Content="Import a fixture list..."/>
              </StackPanel>
            </StackPanel>
            <ListBox x:Name="LstMatches" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled"
                     ItemTemplate="{StaticResource RowTemplate}" VirtualizingPanel.ScrollUnit="Pixel"/>
          </Grid>
        </Border>
      </DockPanel>

      <!-- The match picked and the season so far -->
      <Border Grid.Column="2" Style="{StaticResource Card}">
        <Grid Margin="18,8,6,8">
          <TextBlock x:Name="TxtPick" Text="Start a season to see the league record, form, crowds and scorers here." Foreground="{Soft}" TextWrapping="Wrap" Margin="0,8,12,0"/>
          <ScrollViewer x:Name="SidePanel" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="0,6,12,8">
              <Border x:Name="MatchCard" CornerRadius="8" Background="{Band}" Padding="14,11" Margin="0,0,0,4" Visibility="Collapsed">
                <StackPanel>
                  <TextBlock x:Name="MtWhen" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap"/>
                  <TextBlock x:Name="MtLine" FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,4,0,0"/>
                  <TextBlock x:Name="MtResult" FontWeight="SemiBold" Margin="0,3,0,0" TextWrapping="Wrap"/>
                  <TextBlock x:Name="MtFacts" TextWrapping="Wrap" LineHeight="21" Margin="0,8,0,0"/>
                  <WrapPanel Margin="0,10,0,0">
                    <Button x:Name="BtnEdit" Content="Change..." Style="{StaticResource Small}" ToolTip="Change this match (Enter)"/>
                    <Button x:Name="BtnRemove" Content="Remove" Style="{StaticResource Small}" ToolTip="Take this match off the season (Delete)"/>
                  </WrapPanel>
                </StackPanel>
              </Border>
              <TextBlock x:Name="RecHead" Text="League record" Style="{StaticResource Section}"/>
              <TextBlock x:Name="TxtPosition" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,0,0,6"/>
              <Grid x:Name="RecGrid"/>
              <TextBlock x:Name="TxtAllComps" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,6,0,0"/>
              <TextBlock Text="Form" Style="{StaticResource Section}"/>
              <WrapPanel x:Name="FormPanel"/>
              <TextBlock x:Name="TxtForm" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,6,0,0"/>
              <TextBlock Text="League position" Style="{StaticResource Section}"/>
              <Border x:Name="ChartBox" Height="210" CornerRadius="6" BorderBrush="{Line}" BorderThickness="1" Background="{Field}">
                <Canvas x:Name="PosChart" ClipToBounds="True" Margin="4"/>
              </Border>
              <TextBlock x:Name="TxtChart" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,6,0,0"/>
              <TextBlock Text="League table" Style="{StaticResource Section}"/>
              <TextBlock x:Name="TxtTable" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" Margin="0,0,0,6"/>
              <Grid x:Name="TableGrid"/>
              <WrapPanel Margin="0,8,0,0"><Button x:Name="BtnTable" Content="Add the table..." Style="{StaticResource Small}" ToolTip="Paste in, import or type the league table"/></WrapPanel>
              <TextBlock Text="Crowds" Style="{StaticResource Section}"/>
              <TextBlock x:Name="TxtCrowds" TextWrapping="Wrap" LineHeight="21"/>
              <TextBlock Text="Top scorers" Style="{StaticResource Section}"/>
              <ItemsControl x:Name="LstScorers">
                <ItemsControl.ItemTemplate><DataTemplate>
                  <DockPanel Margin="0,2,0,2">
                    <TextBlock DockPanel.Dock="Right" Text="{Binding Goals}" FontWeight="SemiBold" Margin="10,0,0,0"/>
                    <TextBlock DockPanel.Dock="Left" Text="{Binding Rank}" Foreground="{Soft}" Width="26"/>
                    <TextBlock Text="{Binding Name}" TextTrimming="CharacterEllipsis"/>
                  </DockPanel>
                </DataTemplate></ItemsControl.ItemTemplate>
              </ItemsControl>
              <TextBlock x:Name="TxtScorers" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap"/>
              <TextBlock Text="Records" Style="{StaticResource Section}"/>
              <TextBlock x:Name="TxtRecords" TextWrapping="Wrap" LineHeight="21"/>
              <TextBlock Text="Competitions" Style="{StaticResource Section}"/>
              <TextBlock x:Name="TxtComps" TextWrapping="Wrap" LineHeight="21"/>
              <TextBlock x:Name="TxtSeasonNotes" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,12,0,0"/>
            </StackPanel>
          </ScrollViewer>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function Get-OutcomeBrush([string]$Outcome) { switch ($Outcome) { 'W' { Get-Brush 'Good' } 'L' { Get-Brush 'Bad' } 'D' { Get-Brush 'Warn' } default { Get-Brush 'Soft' } } }

function New-Row($Season, $Match) {
    <# What one line of the list shows. #>
    $d = Get-MatchDate $Match
    $o = Get-Outcome $Match
    $days = [int]($d - (Get-Today)).TotalDays
    $info = New-Object System.Collections.ArrayList
    [void]$info.Add((Get-CompetitionName $Season $Match))
    if ($Match.KickOff) { [void]$info.Add($Match.KickOff) }
    if ($Match.ScoreNote) { [void]$info.Add($Match.ScoreNote) }
    if ($Match.Scorers -and $o) { [void]$info.Add($Match.Scorers) }
    elseif ($Match.Notes) { [void]$info.Add(($Match.Notes -split "`r?`n")[0]) }
    $row = [pscustomobject]@{
        Match = $Match; DayName = $d.ToString('ddd', $script:UK); DayNum = "$($d.Day)"; MonthName = $d.ToString('MMM yy', $script:UK)
        Opponent = $Match.Opponent; Info = ($info -join '  ·  ')
        VenueText = Get-VenueWord $Match.Venue; VenueShow = $(if ($Match.Venue) { 'Visible' } else { 'Collapsed' }); VenueBrush = Get-Brush $(if ($Match.Venue -eq 'H') { 'Accent' } else { 'Soft' })
        Result = $o; ResultShow = $(if ($o) { 'Visible' } else { 'Collapsed' }); ResultBrush = Get-OutcomeBrush $o
        ScoreText = ''; ScoreSize = 18.0; ScoreBrush = Get-Brush 'Ink'; Extra = ''; ExtraBrush = Get-Brush 'Soft'
    }
    if ($o) {
        $row.ScoreText = Format-Score $Match
        $bits = @($(if ("$($Match.Attendance)" -ne '') { "crowd $(Format-Number $Match.Attendance)" }), $(if ("$($Match.Position)" -ne '') { Format-Ordinal $Match.Position })) | Where-Object { $_ }
        $row.Extra = $bits -join '  ·  '
    } elseif ($Match.Postponed) {
        $row.ScoreText = 'Postponed'; $row.ScoreSize = 14.0; $row.ScoreBrush = Get-Brush 'Warn'
    } else {
        $row.ScoreText = if ($Match.KickOff) { $Match.KickOff } else { 'To play' }; $row.ScoreSize = 15.0; $row.ScoreBrush = Get-Brush 'Soft'
        $row.Extra = if ($days -eq 0) { 'Today' } elseif ($days -eq 1) { 'Tomorrow' } elseif ($days -gt 1 -and $days -le 99) { "In $days days" } elseif ($days -lt 0) { 'No score yet' } else { '' }
        $row.ExtraBrush = Get-Brush $(if ($days -lt 0) { 'Warn' } elseif ($days -le [int](Get-SettingDays)) { 'Accent' } else { 'Soft' })
    }
    return $row
}
function Get-SettingDays { $v = "$($script:Settings.NextDays)"; if ($v -match '^\d{1,3}$') { return [int]$v }; return 7 }

function Test-InTab($Match, [string]$Tab) {
    switch ($Tab) {
        'Results' { return (Test-Played $Match) }
        'ToPlay' { return (-not (Test-Played $Match)) }
        'Home' { return ($Match.Venue -eq 'H') }
        'Away' { return ($Match.Venue -eq 'A') }
        default { return $true }
    }
}

function Update-SeasonList {
    $ui = $script:UI
    $script:SeasonLoading = $true
    $ui.CmbSeason.Items.Clear()
    $list = @($script:Seasons | Sort-Object Name, Team -Descending)
    $script:SeasonOrder = $list
    foreach ($s in $list) { [void]$ui.CmbSeason.Items.Add($(if ($s.Team) { "$($s.Name)  ·  $($s.Team)" } else { $s.Name })) }
    if ($script:Season -and $list -notcontains $script:Season) { $script:Season = $null }
    if (-not $script:Season -and $list.Count) {
        $saved = @($list | Where-Object { $_.Id -eq $script:Settings.Season })[0]
        $script:Season = if ($saved) { $saved } else { $list[0] }
    }
    $ui.CmbSeason.SelectedIndex = if ($script:Season) { [array]::IndexOf($list, $script:Season) } else { -1 }
    $ui.CmbSeason.IsEnabled = [bool]$list.Count
    $script:SeasonLoading = $false
    if ($script:Season) { $script:Settings.Season = $script:Season.Id }
}

function Update-CompList {
    $ui = $script:UI
    $keep = [string]$ui.CmbComp.SelectedItem
    $script:CompLoading = $true
    $ui.CmbComp.Items.Clear()
    [void]$ui.CmbComp.Items.Add('All competitions')
    if ($script:Season) { foreach ($c in @($script:Season.Matches | ForEach-Object { Get-CompetitionName $script:Season $_ } | Sort-Object -Unique)) { [void]$ui.CmbComp.Items.Add($c) } }
    $ui.CmbComp.SelectedItem = if ($keep -and $ui.CmbComp.Items.Contains($keep)) { $keep } else { 'All competitions' }
    $script:CompLoading = $false
}

function Get-NextText($Season) {
    <# The banner: the next match (inside the Next match days), and the last result. #>
    $all = Get-SortedMatch $Season
    $t = Get-Today
    $lines = New-Object System.Collections.ArrayList
    $next = @($all | Where-Object { -not (Test-Played $_) -and -not $_.Postponed -and (Get-MatchDate $_) -ge $t })[0]
    if ($next) {
        $d = Get-MatchDate $next; $days = [int]($d - $t).TotalDays
        if ($days -le (Get-SettingDays)) {
            $when = if ($days -eq 0) { 'today' } elseif ($days -eq 1) { 'tomorrow' } else { "on $($d.ToString('dddd d MMMM', $script:UK)), in $days days" }
            [void]$lines.Add("Next match $($when): $(Get-MatchLine $Season $next)$(if ($next.KickOff) { " at $($next.KickOff)" }) ($(Get-CompetitionName $Season $next)$(if ($next.Venue) { ", $((Get-VenueWord $next.Venue).ToLowerInvariant())" })).")
        }
    }
    $late = @($all | Where-Object { -not (Test-Played $_) -and -not $_.Postponed -and (Get-MatchDate $_) -lt $t })
    if ($late.Count) { [void]$lines.Add("$(Format-Plural $late.Count 'match' 'matches') played with no score yet: pick one and press Change... to add it.") }
    $last = @($all | Where-Object { Test-Played $_ })
    if ($last.Count -and $lines.Count) { $m = $last[-1]; [void]$lines.Add("Last result: $(Get-MatchLine $Season $m) ($(switch (Get-Outcome $m) { 'W' { 'won' } 'L' { 'lost' } default { 'drew' } }), $((Get-MatchDate $m).ToString('d MMM', $script:UK))).") }
    return , $lines
}

function Show-Matches {
    <# Rebuilds the season list, the tabs, the matches, the banner and the side panel, and keeps the same match picked. #>
    param($Select)
    $ui = $script:UI
    if (-not $ui) { return }
    if (-not $Select -and $ui.LstMatches.SelectedItem) { $Select = $ui.LstMatches.SelectedItem.Match }
    Update-SeasonList
    Update-CompList
    $s = $script:Season
    $comp = if ($ui.CmbComp.SelectedIndex -gt 0) { [string]$ui.CmbComp.SelectedItem } else { '' }
    $words = @($ui.TxtFind.Text.Trim().ToLowerInvariant() -split '\s+' | Where-Object { $_ })
    $base = @(foreach ($m in (Get-SortedMatch $s)) {
            if ($comp -and (Get-CompetitionName $s $m) -ne $comp) { continue }
            if ($words.Count) {
                $t = (@($m.Opponent, (Get-CompetitionName $s $m), $m.Scorers, $m.Notes, $m.ScoreNote, (Get-VenueWord $m.Venue), (Get-MatchDate $m).ToString('MMMM yyyy', $script:UK)) -join ' ').ToLowerInvariant()
                $ok = $true; foreach ($w in $words) { if (-not $t.Contains($w)) { $ok = $false; break } }
                if (-not $ok) { continue }
            }
            $m
        })
    $keys = @(@('All', 'All matches'), @('Results', 'Results'), @('ToPlay', 'Still to play'), @('Home', 'Home'), @('Away', 'Away'))
    $tabs = foreach ($k in $keys) { [pscustomobject]@{ Key = $k[0]; Name = $k[1]; Count = @($base | Where-Object { Test-InTab $_ $k[0] }).Count } }
    $script:TabsLoading = $true
    $ui.LstTabs.ItemsSource = @($tabs)
    $ui.LstTabs.SelectedItem = @($tabs | Where-Object { $_.Key -eq $script:Tab })[0]
    $script:TabsLoading = $false
    $shown = @($base | Where-Object { Test-InTab $_ $script:Tab })
    if ($script:Tab -eq 'Results') { [array]::Reverse($shown) }   # newest result first
    $rows = @(foreach ($m in $shown) { New-Row $s $m })
    $script:Loading = $true
    $ui.LstMatches.ItemsSource = $rows
    $pick = @($rows | Where-Object { $Select -and $_.Match -eq $Select })[0]
    if ($pick) { $ui.LstMatches.SelectedItem = $pick; $ui.LstMatches.ScrollIntoView($pick) }
    elseif ($rows.Count -and -not $script:Scrolled) {
        # First time: show the next match to play (or the latest result) near the top.
        $script:Scrolled = $true
        $soon = @($rows | Where-Object { -not (Test-Played $_.Match) -and (Get-MatchDate $_.Match) -ge (Get-Today) })[0]
        if ($soon -and $script:Tab -eq 'All') { $ui.LstMatches.ScrollIntoView($rows[-1]); $ui.LstMatches.ScrollIntoView($soon) }
    }
    $script:Loading = $false
    # Summary under the title
    $ui.TxtSummary.Text = if ($s) {
        $lr = Get-Record $s @($s.Matches | Where-Object { Test-LeagueMatch $s $_ })
        (@((Get-TeamName $s), $s.Name, $s.League, $(if ($lr.P) { "played $($lr.P), $(Format-Plural $lr.Pts 'point')" })) | Where-Object { $_ }) -join '  ·  '
    } else { 'No season yet' }
    # Banner
    $lines = if ($s) { Get-NextText $s } else { @() }
    if (@($lines).Count) { $ui.TxtNext.Text = $lines -join "`n"; $ui.NextPanel.Visibility = 'Visible' } else { $ui.NextPanel.Visibility = 'Collapsed' }
    # Empty list
    $ui.EmptyPanel.Visibility = if ($rows.Count) { 'Collapsed' } else { 'Visible' }
    $ui.LstMatches.Visibility = if ($rows.Count) { 'Visible' } else { 'Collapsed' }
    $ui.EmptyButtons.Visibility = if (-not $s -or -not $s.Matches.Count) { 'Visible' } else { 'Collapsed' }
    $ui.BtnEmptyNew.Visibility = if ($s) { 'Collapsed' } else { 'Visible' }
    $ui.BtnEmptyAdd.Visibility = if ($s) { 'Visible' } else { 'Collapsed' }
    $ui.TxtEmpty.Text = if (-not $s) { "No season yet. Start a season with the team you follow and its league, then add the fixtures one by one (Save, add another makes that quick), or import a fixture list from a spreadsheet." }
        elseif (-not $s.Matches.Count) { "No matches in $($s.Name) yet. Add the fixtures as they come out, or import a fixture list from a spreadsheet (CSV or Excel)." }
        elseif ($words.Count -or $comp) { 'No matches match. Clear empties the find box; Competition > All competitions shows every match.' }
        elseif ($script:Tab -eq 'Results') { 'No results yet. Pick a match and press Change... to put the score in.' }
        elseif ($script:Tab -eq 'ToPlay') { 'Every match has been played.' }
        else { 'No matches here.' }
    $ui.BtnExport.IsEnabled = [bool]$s
    Show-Side
}

function Get-SelectedMatch { $r = $script:UI.LstMatches.SelectedItem; if ($r) { return $r.Match } else { return $null } }

function Set-RecordGrid($Season) {
    <# The league record as a small table: All, Home and Away, with P W D L F A GD Pts. #>
    $g = $script:UI.RecGrid
    $g.Children.Clear(); $g.ColumnDefinitions.Clear(); $g.RowDefinitions.Clear()
    $cols = @('', 'P', 'W', 'D', 'L', 'F', 'A', 'GD', 'Pts')
    foreach ($c in $cols) { $cd = New-Object Windows.Controls.ColumnDefinition; $cd.Width = if ($c) { New-Object Windows.GridLength 1, 'Star' } else { New-Object Windows.GridLength 64 }; $g.ColumnDefinitions.Add($cd) }
    $league = @($Season.Matches | Where-Object { Test-LeagueMatch $Season $_ })
    $data = @(@('', $null), @('All', $league), @('Home', @($league | Where-Object Venue -eq 'H')), @('Away', @($league | Where-Object Venue -eq 'A')))
    for ($r = 0; $r -lt $data.Count; $r++) {
        $g.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
        $rec = if ($r) { Get-Record $Season $data[$r][1] } else { $null }
        for ($c = 0; $c -lt $cols.Count; $c++) {
            $tb = New-Object Windows.Controls.TextBlock
            $tb.Margin = '0,3,0,3'
            if ($r -eq 0) { $tb.Text = $cols[$c]; $tb.Foreground = Get-Brush 'Soft'; $tb.FontSize = 12 }
            elseif ($c -eq 0) { $tb.Text = $data[$r][0]; $tb.Foreground = Get-Brush 'Soft' }
            else { $v = $rec[$cols[$c]]; $tb.Text = if ($cols[$c] -eq 'GD' -and $v -gt 0) { "+$v" } else { "$v" }; if ($cols[$c] -eq 'Pts' -or $r -eq 1) { $tb.FontWeight = 'SemiBold' } }
            if ($c) { $tb.HorizontalAlignment = 'Center' }
            [Windows.Controls.Grid]::SetRow($tb, $r); [Windows.Controls.Grid]::SetColumn($tb, $c)
            [void]$g.Children.Add($tb)
        }
    }
}

function Update-PositionChart {
    <# Draws the league position over the season on the canvas: 1st at the top, promotion and relegation places shaded. #>
    $ui = $script:UI; $s = $script:Season
    $cv = $ui.PosChart
    $cv.Children.Clear()
    if (-not $s) { return }
    $pts = @(Get-PositionPoint $s)
    $ui.ChartBox.Visibility = if ($pts.Count) { 'Visible' } else { 'Collapsed' }
    $ui.TxtChart.Text = if ($pts.Count) { '' } else { 'Put the league position in after each league game (League position after, in the match) and the chart draws itself here.' }
    if (-not $pts.Count) { return }
    $W = $cv.ActualWidth; $H = $cv.ActualHeight
    if ($W -lt 50 -or $H -lt 50) { return }
    $max = Get-PositionBottom $s $pts
    $l = 30.0; $r = 10.0; $t = 8.0; $b = 20.0
    $x = { param($i) $l + $(if ($pts.Count -gt 1) { ($W - $l - $r) * $i / ($pts.Count - 1) } else { ($W - $l - $r) / 2 }) }
    $y = { param($p) $t + ($H - $t - $b) * ($p - 1) / [Math]::Max(1, $max - 1) }
    $add = { param($e) [void]$cv.Children.Add($e) }
    $band = {
        param($y1, $y2, $key)
        $rc = New-Object Windows.Shapes.Rectangle
        $rc.Width = $W - $l - $r; $rc.Height = [Math]::Max(0, $y2 - $y1); $rc.Fill = Get-Brush $key; $rc.Opacity = 0.16
        [Windows.Controls.Canvas]::SetLeft($rc, $l); [Windows.Controls.Canvas]::SetTop($rc, $y1); & $add $rc
    }
    if ($s.Up) { & $band $t (& $y ($s.Up + 0.5)) 'Good' }
    if ($s.Down -and $s.Teams) { & $band (& $y ($s.Teams - $s.Down + 0.5)) ($H - $b) 'Bad' }
    foreach ($p in (Get-PositionTick $max)) {
        $yy = & $y $p
        $ln = New-Object Windows.Shapes.Line; $ln.X1 = $l; $ln.X2 = $W - $r; $ln.Y1 = $yy; $ln.Y2 = $yy; $ln.Stroke = Get-Brush 'Line'; $ln.StrokeThickness = 1
        & $add $ln
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = "$p"; $tb.FontSize = 11; $tb.Foreground = Get-Brush 'Soft'; $tb.Width = $l - 6; $tb.TextAlignment = 'Right'
        [Windows.Controls.Canvas]::SetLeft($tb, 0); [Windows.Controls.Canvas]::SetTop($tb, $yy - 8); & $add $tb
    }
    $poly = New-Object Windows.Shapes.Polyline
    $poly.Stroke = Get-Brush 'Accent'; $poly.StrokeThickness = 2.5; $poly.StrokeLineJoin = 'Round'
    for ($i = 0; $i -lt $pts.Count; $i++) { [void]$poly.Points.Add((New-Object Windows.Point (& $x $i), (& $y $pts[$i].Position))) }
    & $add $poly
    $dot = if ($pts.Count -gt 40) { 4.0 } else { 7.0 }
    for ($i = 0; $i -lt $pts.Count; $i++) {
        $m = $pts[$i]
        $el = New-Object Windows.Shapes.Ellipse; $el.Width = $dot; $el.Height = $dot; $el.Fill = Get-OutcomeBrush (Get-Outcome $m); $el.Stroke = Get-Brush 'Card'; $el.StrokeThickness = 1
        $el.ToolTip = "$((Get-MatchDate $m).ToString('ddd d MMM', $script:UK)): $(Get-MatchLine $s $m)`n$(Format-Ordinal $m.Position) after it"
        $el.Cursor = [Windows.Input.Cursors]::Hand; $el.Tag = $m
        $el.Add_MouseLeftButtonUp({ $mm = $this.Tag; $script:Tab = 'All'; $ui = $script:UI; $ui.TxtFind.Text = ''; $ui.CmbComp.SelectedIndex = 0; Show-Matches -Select $mm })
        [Windows.Controls.Canvas]::SetLeft($el, (& $x $i) - $dot / 2); [Windows.Controls.Canvas]::SetTop($el, (& $y $m.Position) - $dot / 2); & $add $el
    }
    foreach ($e in @(@(0, 'Left'), @(($pts.Count - 1), 'Right'))) {
        if ($e[0] -eq 0 -and $e[1] -eq 'Right') { continue }
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = (Get-MatchDate $pts[$e[0]]).ToString('d MMM', $script:UK); $tb.FontSize = 11; $tb.Foreground = Get-Brush 'Soft'
        $tb.Width = 80; $tb.TextAlignment = $e[1]
        [Windows.Controls.Canvas]::SetLeft($tb, $(if ($e[1] -eq 'Left') { $l } else { $W - $r - 80 })); [Windows.Controls.Canvas]::SetTop($tb, $H - $b + 3); & $add $tb
    }
}

function Show-Side {
    <# The match picked (if any) and the season so far. #>
    $ui = $script:UI; $s = $script:Season
    $ui.SidePanel.Visibility = if ($s) { 'Visible' } else { 'Collapsed' }
    $ui.TxtPick.Visibility = if ($s) { 'Collapsed' } else { 'Visible' }
    if (-not $s) { return }
    # The match
    $m = Get-SelectedMatch
    $ui.MatchCard.Visibility = if ($m) { 'Visible' } else { 'Collapsed' }
    if ($m) {
        $d = Get-MatchDate $m
        $ui.MtWhen.Text = (@($d.ToString('dddd d MMMM yyyy', $script:UK), $m.KickOff, (Get-CompetitionName $s $m), (Get-VenueWord $m.Venue)) | Where-Object { $_ }) -join '  ·  '
        $ui.MtLine.Text = Get-MatchLine $s $m
        $o = Get-Outcome $m
        $ui.MtResult.Text = switch ($o) { 'W' { 'Won' } 'L' { 'Lost' } 'D' { 'Drew' } default { if ($m.Postponed) { 'Postponed' } elseif ($d -lt (Get-Today)) { 'No score yet: Change... puts it in' } else { $days = [int]($d - (Get-Today)).TotalDays; if ($days -eq 0) { 'Today' } elseif ($days -eq 1) { 'Tomorrow' } else { "In $days days" } } } }
        if ($m.ScoreNote -and $o) { $ui.MtResult.Text += " ($($m.ScoreNote))" }
        $ui.MtResult.Foreground = if ($o) { Get-OutcomeBrush $o } else { Get-Brush $(if ($m.Postponed -or $d -lt (Get-Today)) { 'Warn' } else { 'Accent' }) }
        $facts = @(
            $(if ("$($m.Attendance)" -ne '') { "Crowd: $(Format-Number $m.Attendance)" }),
            $(if ("$($m.Position)" -ne '') { "League position after: $(Format-Ordinal $m.Position)$(if ($s.Teams) { " of $($s.Teams)" })" }),
            $(if ($m.Scorers) { "Scorers: $($m.Scorers)" }),
            $(if ($m.Notes) { $m.Notes })) | Where-Object { $_ }
        $ui.MtFacts.Text = $facts -join "`n"
        $ui.MtFacts.Visibility = if ($facts) { 'Visible' } else { 'Collapsed' }
    }
    # League record
    $all = Get-SortedMatch $s
    $league = @($all | Where-Object { Test-LeagueMatch $s $_ })
    $rec = Get-Record $s $league
    $ui.RecHead.Text = if ($s.League) { "League record: $($s.League)" } else { 'League record' }
    $ui.TxtPosition.Text = Get-PositionLine $s $rec
    $ui.TxtPosition.Visibility = if ($ui.TxtPosition.Text) { 'Visible' } else { 'Collapsed' }
    Set-RecordGrid $s
    $every = Get-Record $s $all
    $ui.TxtAllComps.Text = if ($every.P -ne $rec.P) { "All competitions: played $($every.P), won $($every.W), drew $($every.D), lost $($every.L), goals $($every.F)-$($every.A)" } else { '' }
    $ui.TxtAllComps.Visibility = if ($ui.TxtAllComps.Text) { 'Visible' } else { 'Collapsed' }
    # Form: the last six results, oldest on the left
    $ui.FormPanel.Children.Clear()
    $last = @($all | Where-Object { Test-Played $_ } | Select-Object -Last 6)
    foreach ($x in $last) {
        $o = Get-Outcome $x
        $bd = New-Object Windows.Controls.Border
        $bd.Width = 30; $bd.Height = 28; $bd.CornerRadius = 5; $bd.Margin = '0,0,6,0'; $bd.Background = Get-OutcomeBrush $o
        $bd.ToolTip = "$((Get-MatchDate $x).ToString('ddd d MMM', $script:UK)): $(Get-MatchLine $s $x)"
        $tb = New-Object Windows.Controls.TextBlock; $tb.Text = $o; $tb.Foreground = Get-Brush 'AccentInk'; $tb.FontWeight = 'Bold'; $tb.HorizontalAlignment = 'Center'; $tb.VerticalAlignment = 'Center'
        $bd.Child = $tb
        [void]$ui.FormPanel.Children.Add($bd)
    }
    $ui.TxtForm.Text = if ($last.Count) { "The last $(Format-Plural $last.Count 'result') in all competitions, the latest on the right. Hover over one for the score." } else { 'The last six results show here once matches have scores.' }
    Update-PositionChart
    Set-TableGrid $s
    $ui.TxtCrowds.Text = (Get-CrowdLine $s) -join "`n"
    $sc = @(Get-ScorerTotal $all | Select-Object -First 10)
    $n = 0
    $ui.LstScorers.ItemsSource = @(foreach ($x in $sc) { $n++; [pscustomobject]@{ Rank = "$n."; Name = $x.Name; Goals = $x.Goals } })
    $ui.TxtScorers.Text = if ($sc.Count) { '' } else { 'Type the goalscorers into a match (such as Smith 2, Jones) and the top scorers add up here.' }
    $ui.TxtScorers.Visibility = if ($sc.Count) { 'Collapsed' } else { 'Visible' }
    $ui.TxtRecords.Text = (Get-RecordLine $s) -join "`n"
    $ui.TxtComps.Text = (Get-CompetitionLine $s) -join "`n"
    $ui.TxtSeasonNotes.Text = $s.Notes
    $ui.TxtSeasonNotes.Visibility = if ($s.Notes) { 'Visible' } else { 'Collapsed' }
}

function Save-AndShow($Match, [string]$Message) {
    Save-Seasons
    if ($Match -and -not (Test-InTab $Match $script:Tab)) { $script:Tab = 'All' }
    Show-Matches -Select $Match
    if ($Message) { Set-Status $Message 'Good' }
}

function Get-NewMatchStart($Season, $After) {
    <# What a new match starts with: a week after the last one (or today), the same kick-off and the league. #>
    $last = if ($After) { $After } else { @(Get-SortedMatch $Season)[-1] }
    $d = if ($last) { (Get-MatchDate $last).AddDays(7) } else { Get-Today }
    return @{ Date = $d.ToString('yyyy-MM-dd'); KickOff = $(if ($last) { $last.KickOff } else { '' }); Venue = $(if ($last -and $last.Venue -eq 'H') { 'A' } else { 'H' })
        Competition = $(if ($last -and $last.Competition) { $last.Competition } else { $Season.League }) }
}

function Add-Match {
    $s = $script:Season
    if (-not $s) { New-Season; $s = $script:Season; if (-not $s) { return } }
    $start = Get-NewMatchStart $s $null
    $n = 0; $saved = $null
    while ($true) {
        $r = Show-EditMatch $s $null $start
        if (-not $r.Saved) { break }
        [void]$s.Matches.Add($r.Saved); $saved = $r.Saved; $n++
        Save-Seasons
        if (-not $r.Next) { break }
        Show-Matches -Select $saved
        $start = Get-NewMatchStart $s $saved
    }
    if ($saved) { Save-AndShow $saved $(if ($n -gt 1) { "Added $n matches." } else { "Added $(Get-MatchLine $s $saved)." }) }
}
function Edit-Match {
    $s = $script:Season; $m = Get-SelectedMatch; if (-not $s -or -not $m) { return }
    $r = Show-EditMatch $s $m
    if ($r.Saved) { Save-AndShow $m "Saved $(Get-MatchLine $s $m)." }
}
function Remove-Match {
    $s = $script:Season; $m = Get-SelectedMatch; if (-not $s -or -not $m) { return }
    if (-not (Show-AppMessage "Take $(Get-MatchLine $s $m) ($((Get-MatchDate $m).ToString('d MMM yyyy', $script:UK))) off the season? (A backup can bring it back.)" 'Remove' 'Remove' 'Cancel')) { return }
    [void]$s.Matches.Remove($m)
    Save-Seasons; Show-Matches
    Set-Status "Removed $($m.Opponent), $((Get-MatchDate $m).ToString('d MMM yyyy', $script:UK))."
}
function New-Season {
    $new = Show-EditSeason $null $script:Season
    if (-not $new) { return }
    $script:Seasons.Add($new); $script:Season = $new
    $script:Tab = 'All'
    Save-Seasons; Show-Matches
    Set-Status "Started $($new.Name)$(if ($new.Team) { " for $($new.Team)" }). Add match puts the fixtures in, or Import... reads a fixture list." 'Good'
}
function Edit-Season {
    $s = $script:Season; if (-not $s) { return }
    if (Show-EditSeason $s) { Save-Seasons; Show-Matches; Set-Status "Saved $($s.Name)." 'Good' }
}
function Remove-Season {
    $s = $script:Season; if (-not $s) { return }
    if (-not (Show-AppMessage "Remove the $($s.Name) season$(if ($s.Team) { " for $($s.Team)" }), with its $(Format-Plural $s.Matches.Count 'match' 'matches')? (A backup can bring it back.)" 'Remove a season' 'Remove' 'Cancel')) { return }
    [void]$script:Seasons.Remove($s); $script:Season = $null
    Save-Seasons; Show-Matches
    Set-Status "Removed $($s.Name)."
}
#endregion SCREEN


# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
$script:StartLook = $script:Settings.Look
$script:Tab = 'All'
try {
    Read-Seasons
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width  = [Math]::Min($area.Width, [Math]::Max(1560, $area.Width * 0.82))
    $window.Height = [Math]::Min($area.Height, [Math]::Max(880, $area.Height * 0.85))
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
        $vs = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
        $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
        if ($wd -ge 1000 -and $ht -ge 600 -and $l -ge $vl - 50 -and $tp -ge $vt - 50 -and $l + 200 -le $vl + $vs -and $tp + 100 -le $vt + $vh) {
            if ($wd -lt $window.Width) { $wd = $window.Width; if ($l + $wd -gt $area.Right) { $l = [Math]::Max($area.Left, $area.Right - $wd) } }   # never narrower than the default
            $window.WindowStartupLocation = 'Manual'; $window.Left = $l; $window.Top = $tp; $window.Width = $wd; $window.Height = $ht
            if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
        }
    }
    $zoom = [Math]::Max(1.0, [Math]::Min(1.3, $area.Width / 1900.0))
    if ($zoom -gt 1.01) { $window.FindName('Root').LayoutTransform = New-Object Windows.Media.ScaleTransform $zoom, $zoom }
    if ($script:AppIcon) { $window.Icon = $script:AppIcon }
    $ui = @{}
    foreach ($n in 'Root', 'ImgLogo', 'TxtSummary', 'CmbSeason', 'BtnSeason', 'BtnImport', 'BtnExport', 'BtnBackup', 'BtnAdd', 'BtnSettings', 'BtnHelp', 'BtnAbout', 'TxtStatus',
        'NextPanel', 'TxtNext', 'LstTabs', 'CmbComp', 'BtnClearFind', 'TxtFind', 'TxtFindHint', 'EmptyPanel', 'TxtEmpty', 'EmptyButtons', 'BtnEmptyNew', 'BtnEmptyAdd', 'BtnEmptyImport', 'LstMatches',
        'TxtPick', 'SidePanel', 'MatchCard', 'MtWhen', 'MtLine', 'MtResult', 'MtFacts', 'BtnEdit', 'BtnRemove', 'RecHead', 'TxtPosition', 'RecGrid', 'TxtAllComps',
        'FormPanel', 'TxtForm', 'ChartBox', 'PosChart', 'TxtChart', 'TxtTable', 'TableGrid', 'BtnTable', 'TxtCrowds', 'LstScorers', 'TxtScorers', 'TxtRecords', 'TxtComps', 'TxtSeasonNotes') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Football-Season-Tracker.png'

    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnAdd.Add_Click({ Invoke-Safely { Add-Match } })
    $ui.BtnEmptyAdd.Add_Click({ Invoke-Safely { Add-Match } })
    $ui.BtnEmptyNew.Add_Click({ Invoke-Safely { New-Season } })
    $ui.BtnEmptyImport.Add_Click({ Invoke-Safely { Show-Import } })
    $ui.BtnImport.Add_Click({
            $items = @('A fixture list or results (CSV or Excel)...', { Show-Import }, 'Fixtures CSV layout and example file...', { Show-CsvLayout 'Fixtures' })
            if ($script:Season) { $items += @('A league table...', { Edit-Table }, 'League table CSV layout and example file...', { Show-CsvLayout 'Table' }) }
            Show-MenuOn $ui.BtnImport $items
        })
    $ui.BtnSeason.Add_Click({
            $items = @('New season...', { New-Season })
            if ($script:Season) { $items += @("Change $($script:Season.Name)...", { Edit-Season }, "Remove $($script:Season.Name)...", { Remove-Season }) }
            Show-MenuOn $ui.BtnSeason $items
        })
    $ui.BtnExport.Add_Click({ Show-MenuOn $ui.BtnExport @('The season as a spreadsheet (CSV)...', { Export-SeasonCsv }, 'The season as a page to print...', { Export-SeasonPage }, 'Fixtures for your calendar (.ics)...', { Export-Calendar }) })
    $ui.BtnBackup.Add_Click({ Show-MenuOn $ui.BtnBackup @('Save a backup (zip)...', { Save-Backup }, 'Restore a backup...', { Restore-Backup }) })
    $ui.CmbSeason.Add_SelectionChanged({
            if ($script:SeasonLoading -or $ui.CmbSeason.SelectedIndex -lt 0) { return }
            $script:Season = $script:SeasonOrder[$ui.CmbSeason.SelectedIndex]; $script:Scrolled = $false
            $ui.LstMatches.SelectedItem = $null
            Invoke-Safely { Show-Matches }
        })
    $ui.LstTabs.Add_SelectionChanged({ if ($script:TabsLoading -or -not $ui.LstTabs.SelectedItem) { return }; $script:Tab = $ui.LstTabs.SelectedItem.Key; Invoke-Safely { Show-Matches } })
    $ui.CmbComp.Add_SelectionChanged({ if (-not $script:CompLoading -and $script:UI) { Invoke-Safely { Show-Matches } } })
    $ui.BtnClearFind.Add_Click({ $ui.TxtFind.Text = ''; $ui.TxtFind.Focus() | Out-Null })
    $ui.TxtFind.Add_TextChanged({ $ui.BtnClearFind.IsEnabled = [bool]$ui.TxtFind.Text; $ui.TxtFindHint.Visibility = if ($ui.TxtFind.Text) { 'Collapsed' } else { 'Visible' }; Invoke-Safely { Show-Matches } })
    $ui.LstMatches.Add_SelectionChanged({ if (-not $script:Loading) { Invoke-Safely { Show-Side } } })
    $ui.LstMatches.Add_MouseDoubleClick({ Invoke-Safely { Edit-Match } })
    $ui.LstMatches.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-Safely { Edit-Match } } elseif ($e.Key -eq 'Delete') { $e.Handled = $true; Invoke-Safely { Remove-Match } } })
    $ui.BtnEdit.Add_Click({ Invoke-Safely { Edit-Match } })
    $ui.BtnRemove.Add_Click({ Invoke-Safely { Remove-Match } })
    $ui.BtnTable.Add_Click({ Invoke-Safely { Edit-Table } })
    $ui.PosChart.Add_SizeChanged({ Invoke-Safely { Update-PositionChart } })
    $window.Add_PreviewKeyDown({
            param($s, $e)
            $ctrl = [Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control
            if ($ctrl -and $e.Key -eq 'N') { $e.Handled = $true; Invoke-Safely { Add-Match } }
            elseif ($ctrl -and $e.Key -eq 'F') { $e.Handled = $true; $ui.TxtFind.Focus() | Out-Null; $ui.TxtFind.SelectAll() }
            elseif ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help }
        })

    $window.Add_ContentRendered({
            Invoke-Safely {
                Show-Matches
                if ($env:FST_TEST_HOOK) { . $env:FST_TEST_HOOK }
            }
        })
    $window.Add_Closing({
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void][Windows.MessageBox]::Show("$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath", $script:AppName, 'OK', 'Error')
    exit 1
}
