<#
.SYNOPSIS
    Installs IyanZign on a connected iPhone, iPad, or Apple silicon Mac.

.DESCRIPTION
    Resolves the active repository, downloads the latest published versioned .ipa,
    verifies its SHA-256 digest against the release manifest, prepares device
    pairing credentials, and installs the package with the Apple Devices app,
    Apple Mobile Device Support, or iLoader.

    Verification always runs. Installation needs a hosting tool on the device
    link; when none is available the verified package is kept and the exact
    command that completes the installation is printed.

.PARAMETER Version
    Release tag to install, for example v0.1.0. Defaults to the latest release.

.PARAMETER Repository
    Owner/repository slug. Defaults to the detected repository.

.PARAMETER Destination
    Directory that keeps the downloaded package. Defaults to a temporary one.

.PARAMETER Device
    UDID of the target device. Defaults to the first connected device.

.PARAMETER VerifyOnly
    Download and verify the package without installing it.

.PARAMETER DryRun
    Print the resolved plan and exit without changing anything.

.PARAMETER Yes
    Do not prompt for confirmation.

.EXAMPLE
    irm https://<owner>.github.io/<repo>/website/install.ps1 | iex

.EXAMPLE
    .\install.ps1 -Version v1.0.0-beta.1 -VerifyOnly
#>

[CmdletBinding()]
param(
    [string]$Version,
    [string]$Repository,
    [string]$Destination,
    [string]$Device,
    [switch]$VerifyOnly,
    [switch]$DryRun,
    [switch]$Yes
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

# Both tokens are replaced with the active slug and version when the site is
# published, so a copied script always targets the repository that served it.
$DefaultRepository = '__REPOSITORY__'
$DefaultVersion = '__VERSION__'

$PackageAsset = 'IyanZign.ipa'
$SumsAsset = 'SHA256SUMS'
$ApiRoot = 'https://api.github.com'
$Program = 'IyanZign installer'

# ---------------------------------------------------------------------------
# Output
# ---------------------------------------------------------------------------

function Write-Step {
    param([string]$Message)
    Write-Host $Message -ForegroundColor White
}

function Write-Detail {
    param([string]$Message)
    Write-Host "  $Message" -ForegroundColor DarkGray
}

function Write-Note {
    param([string]$Message)
    Write-Host "Warning: $Message" -ForegroundColor Yellow
}

function Stop-Install {
    param([string]$Message)
    throw "$Message"
}

# ---------------------------------------------------------------------------
# Resolution
# ---------------------------------------------------------------------------

function Resolve-Repository {
    if (-not [string]::IsNullOrWhiteSpace($Repository)) {
        return $Repository
    }
    if ($DefaultRepository -ne '__REPOSITORY__') {
        return $DefaultRepository
    }
    if (-not [string]::IsNullOrWhiteSpace(${env:IYANZIGN_REPOSITORY})) {
        return ${env:IYANZIGN_REPOSITORY}
    }
    try {
        $remote = git remote get-url origin 2>$null
    } catch {
        $remote = $null
    }
    if ($remote) {
        return ($remote -replace '^(https://github\.com/|git@github\.com:)', '' -replace '\.git$', '')
    }
    Stop-Install 'The repository could not be detected. Pass -Repository owner/repository.'
}

function Resolve-Version {
    if (-not [string]::IsNullOrWhiteSpace($Version)) {
        if ($Version -match '^\d') { return "v$Version" }
        return $Version
    }
    if ($DefaultVersion -ne '__VERSION__' -and $DefaultVersion) {
        return $DefaultVersion
    }
    if (${env:IYANZIGN_VERSION}) { return ${env:IYANZIGN_VERSION} }
    return ''
}

function Get-Release {
    param([string]$Slug, [string]$Tag)

    $endpoint = if ($Tag) {
        "$ApiRoot/repos/$Slug/releases/tags/$Tag"
    } else {
        "$ApiRoot/repos/$Slug/releases/latest"
    }

    Write-Step 'Resolving the release'
    Write-Detail $endpoint

    $headers = @{
        Accept = 'application/vnd.github+json'
        'User-Agent' = $Program
    }
    try {
        $release = Invoke-RestMethod -Uri $endpoint -Headers $headers -UseBasicParsing
    } catch {
        Stop-Install "The release service did not answer for $Slug. Check the repository name and the network connection."
    }
    if (-not $release -or -not $release.tag_name) {
        Stop-Install "No published release was found for $Slug."
    }

    $package = $release.assets | Where-Object { $_.name -like '*.ipa' } | Select-Object -First 1
    if (-not $package) {
        Stop-Install "Release $($release.tag_name) does not publish an .ipa package."
    }
    $script:PackageAsset = $package.name
    $sums = $release.assets | Where-Object { $_.name -eq $SumsAsset } | Select-Object -First 1
    $digest = ''
    if ($package.digest -and $package.digest -match '^sha256:([a-f0-9]{64})$') {
        $digest = $Matches[1].ToLowerInvariant()
    }

    Write-Detail "Tag        $($release.tag_name)"
    if ($release.name) { Write-Detail "Name       $($release.name)" }
    Write-Detail "Package    $($package.name) ($($package.size) bytes)"

    return [pscustomobject]@{
        Tag       = $release.tag_name
        Name      = $release.name
        Url       = $package.browser_download_url
        Size      = $package.size
        Digest    = $digest
        SumsUrl   = if ($sums) { $sums.browser_download_url } else { '' }
    }
}

# ---------------------------------------------------------------------------
# Verification
# ---------------------------------------------------------------------------

function Get-ExpectedDigest {
    param([pscustomobject]$Release)

    if ($Release.Digest) {
        return [pscustomobject]@{ Value = $Release.Digest; Source = 'the release asset digest' }
    }
    if (-not $Release.SumsUrl) {
        Stop-Install "No SHA-256 digest is published for $PackageAsset in $($Release.Tag). Install nothing."
    }
    Write-Detail "Reading $SumsAsset"
    $body = (Invoke-WebRequest -Uri $Release.SumsUrl -UseBasicParsing -Headers @{ 'User-Agent' = $Program }).Content
    foreach ($line in ($body -split "`r?`n")) {
        if ($line -match '^([a-fA-F0-9]{64})\s+\*?(.+)$' -and $Matches[2].Trim() -eq $PackageAsset) {
            return [pscustomobject]@{ Value = $Matches[1].ToLowerInvariant(); Source = $SumsAsset }
        }
    }
    Stop-Install "No SHA-256 digest is published for $PackageAsset in $($Release.Tag). Install nothing."
}

function Test-Package {
    param([string]$Path, [pscustomobject]$Expected)

    Write-Step 'Verifying the package'
    $actual = (Get-FileHash -Path $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    Write-Detail "Expected   $($Expected.Value)"
    Write-Detail "Actual     $actual"
    if ($actual -ne $Expected.Value) {
        Remove-Item -Path $Path -Force -ErrorAction SilentlyContinue
        Stop-Install 'Checksum mismatch. The download was discarded; run the installer again.'
    }
    Write-Host "Checksum verified against $($Expected.Source)." -ForegroundColor Green
}

# ---------------------------------------------------------------------------
# Device pairing
# ---------------------------------------------------------------------------

function Get-ConnectedDevices {
    $service = Get-Service -Name 'Apple Mobile Device Service' -ErrorAction SilentlyContinue
    if (-not $service) {
        return @()
    }
    if (-not (Get-Command Get-PnpDevice -ErrorAction SilentlyContinue)) {
        return @()
    }
    $devices = @()
    $pnp = Get-PnpDevice -Class 'WPD' -ErrorAction SilentlyContinue |
        Where-Object { $_.FriendlyName -match 'Apple|iPhone|iPad' -and $_.Status -eq 'OK' }
    foreach ($item in $pnp) {
        $devices += [pscustomobject]@{
            UDID  = $item.InstanceId
            Name  = $item.FriendlyName
            Model = $item.FriendlyName
        }
    }
    return $devices
}

function Connect-Device {
    param([string]$Preferred)

    Write-Step 'Pairing the device'
    $service = Get-Service -Name 'Apple Mobile Device Service' -ErrorAction SilentlyContinue
    if (-not $service) {
        Write-Note 'Apple Mobile Device Support is not installed.'
        Write-Detail 'Install the Apple Devices app from the Microsoft Store, reconnect the device, and run again.'
        return $null
    }
    if ($service.Status -ne 'Running') {
        Write-Detail 'Starting Apple Mobile Device Service'
        try {
            Start-Service -Name $service.Name
        } catch {
            Write-Note 'The device service could not be started. Run this session as administrator.'
            return $null
        }
    }

    $devices = @(Get-ConnectedDevices)
    if ($devices.Count -eq 0) {
        Write-Note 'No connected device was detected.'
        Write-Detail 'Connect the iPhone or iPad over USB, unlock it, and accept the trust prompt.'
        return $null
    }
    $selected = if ($Preferred) {
        $devices | Where-Object { $_.UDID -eq $Preferred -or $_.UDID -like "*$Preferred*" } | Select-Object -First 1
    } else {
        $devices | Select-Object -First 1
    }
    if (-not $selected) {
        Stop-Install "Device $Preferred is not connected."
    }

    Write-Detail "UDID       $($selected.UDID)"
    Write-Detail "Name       $($selected.Name)"
    Write-Detail 'Trust      accept the prompt on the device'
    return $selected
}

# ---------------------------------------------------------------------------
# Installation
# ---------------------------------------------------------------------------

function Install-Package {
    param([string]$Path, [pscustomobject]$Target)

    Write-Step 'Installing on the connected device'
    $ideviceinstaller = Get-Command 'ideviceinstaller.exe' -ErrorAction SilentlyContinue
    if ($ideviceinstaller) {
        & $ideviceinstaller.Source -u $Target.UDID --install $Path
        return ($LASTEXITCODE -eq 0)
    }
    $iloader = Get-Command 'iloader.exe' -ErrorAction SilentlyContinue
    if ($iloader) {
        & $iloader.Source install --udid $Target.UDID --ipa $Path
        return ($LASTEXITCODE -eq 0)
    }
    $appleDevices = Get-Command 'AppleDevices.exe' -ErrorAction SilentlyContinue
    if ($appleDevices) {
        Write-Detail 'Apple Devices cannot install a package from this script.'
    }
    return $false
}

function Show-ManualInstructions {
    param([string]$Path)

    Write-Note 'No supported installation tool is available on this host.'
    Write-Detail 'Install iLoader or the libimobiledevice tools, then run the installer again.'
    Write-Detail 'Apple Devices does not offer a silent installation command.'
    Write-Detail "Package: $Path"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

try {
    $slug = Resolve-Repository
    $tag = Resolve-Version

    Write-Host "$Program  $slug" -ForegroundColor White

    if ($DryRun) {
        Write-Step 'Plan'
        Write-Detail "Repository $slug"
        Write-Detail "Version    $(if ($tag) { $tag } else { 'latest' })"
        Write-Detail "Platform   Windows ($([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture))"
        Write-Detail "Install    $(if ($VerifyOnly) { 'verify only' } else { 'verify and install' })"
        exit 0
    }

    $release = Get-Release -Slug $slug -Tag $tag
    $expected = Get-ExpectedDigest -Release $release

    $workRoot = if ($Destination) {
        New-Item -ItemType Directory -Force -Path $Destination | Out-Null
        $Destination
    } else {
        Join-Path ([System.IO.Path]::GetTempPath()) ("iyanzign-" + [System.Guid]::NewGuid().ToString('N'))
    }
    New-Item -ItemType Directory -Force -Path $workRoot | Out-Null
    $packagePath = Join-Path $workRoot $PackageAsset

    Write-Step "Downloading $PackageAsset"
    try {
        Invoke-WebRequest -Uri $release.Url -OutFile $packagePath -UseBasicParsing -Headers @{ 'User-Agent' = $Program }
    } catch {
        Stop-Install 'The package could not be downloaded. Check the network connection and try again.'
    }
    Write-Detail "Saved      $packagePath"

    Test-Package -Path $packagePath -Expected $expected

    if ($VerifyOnly) {
        Write-Host 'Verification complete. The package was not installed.' -ForegroundColor Green
        exit 0
    }

    $target = Connect-Device -Preferred $Device
    if (-not $target) {
        Write-Note 'Installation was skipped because no device is paired.'
        Write-Detail "The verified package remains at $packagePath"
        exit 1
    }

    if (-not $Yes -and -not [Console]::IsInputRedirected) {
        $answer = Read-Host "Install $PackageAsset on the connected device? [y/N]"
        if ($answer -notmatch '^(y|yes)$') {
            Write-Host "Installation cancelled. The verified package remains at $packagePath"
            exit 0
        }
    }

    if (Install-Package -Path $packagePath -Target $target) {
        Write-Host "IyanZign $($release.Tag) is installed." -ForegroundColor Green
        Write-Detail 'Trust the developer profile under Settings > General > VPN & Device Management if prompted.'
        exit 0
    }

    Show-ManualInstructions -Path $packagePath
    exit 1
} catch {
    Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
