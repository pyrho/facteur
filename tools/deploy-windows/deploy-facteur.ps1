# deploy-facteur.ps1 -- install a Facteur release zip into the WoW: Forever client.
# Windows PowerShell 5.1+ (ships with Windows 10/11). No admin rights needed.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File deploy-facteur.ps1 -Zip "C:\path\Facteur-0.29.33-abc1234.zip"
# or just drag the zip onto deploy-facteur.cmd
#
# Rules it keeps (same as the gateway's deploy.sh):
#   * the install is a MIRROR: the whole Facteur folder is replaced, never a partial file sync
#   * the old folder is MOVED to a backup outside AddOns (never deleted), with its version in the name
#   * no entry outside Facteur/, no .., no absolute paths, no WTF/SavedVariables
#   * version read back from the installed toc AND Core/Core.lua before it calls it done
#   * no game automation: the player does /reload and the in-game checks himself

param(
    [Parameter(Mandatory = $true, Position = 0)][string]$Zip,
    [string]$Addons = "${env:ProgramFiles(x86)}\Battle.net\World of Warcraft\_forever_\Interface\AddOns"
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null

function Fail([string]$msg) {
    Write-Host "FAIL: $msg" -ForegroundColor Red
    exit 1
}

# ---------------------------------------------------------------- inputs
try { $Zip = (Resolve-Path -LiteralPath $Zip).Path } catch { Fail "no zip at $Zip" }
if (-not (Test-Path -LiteralPath $Zip -PathType Leaf)) { Fail "no zip at $Zip" }
$Dest = Join-Path $Addons 'Facteur'
if ($Dest -notmatch '(?i)AddOns\\Facteur$') { Fail "refusing an addon dir that is not ...\AddOns\Facteur: $Dest" }
if ($Addons -match '(?i)WTF|SavedVariables') { Fail "refusing WTF/SavedVariables as a destination: $Addons" }
$BackupRoot = Join-Path $env:USERPROFILE 'Facteur-deploy-backups'

# ---------------------------------------------------------------- inspect the zip
$archive = [System.IO.Compression.ZipFile]::OpenRead($Zip)
try {
    $names = @($archive.Entries | ForEach-Object { $_.FullName })
    if ($names.Count -eq 0) { Fail "the zip is empty: $Zip" }
    foreach ($n in $names) {
        $norm = ($n -replace '\\', '/')
        if ($norm -match '(^|/)\.\.(/|$)' -or $norm.StartsWith('/') -or $norm -match '^[A-Za-z]:') {
            Fail "unsafe entry path: $n"
        }
        if ($norm -notmatch '^Facteur/') { Fail "entry outside the Facteur folder: $n" }
        if ($norm -match '(?i)(^|/)(WTF|SavedVariables)(/|$)') { Fail "entry touches WTF/SavedVariables: $n" }
    }
    $tocEntry = $archive.GetEntry('Facteur/Facteur.toc')
    if (-not $tocEntry) { Fail "the zip has no Facteur/Facteur.toc -- not a Facteur release" }
    $r = New-Object System.IO.StreamReader($tocEntry.Open())
    try { $tocText = $r.ReadToEnd() } finally { $r.Dispose() }
    $m = [regex]::Match($tocText, '(?m)^## Version:\s*(\S+)')
    if (-not $m.Success) { Fail "no ## Version line inside the zip's toc" }
    $newVer = $m.Groups[1].Value
} finally { $archive.Dispose() }

# ---------------------------------------------------------------- outgoing version + backup
$oldVer = 'unknown'
$oldToc = Join-Path $Dest 'Facteur.toc'
if (Test-Path -LiteralPath $oldToc) {
    $om = [regex]::Match((Get-Content -LiteralPath $oldToc -Raw), '(?m)^## Version:\s*(\S+)')
    if ($om.Success) { $oldVer = $om.Groups[1].Value }
}
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$backup = Join-Path $BackupRoot ("Facteur-$oldVer-$stamp")
if (Test-Path -LiteralPath $Dest) {
    New-Item -ItemType Directory -Force -Path $BackupRoot | Out-Null
    if (Test-Path -LiteralPath $backup) { Fail "backup path already exists: $backup" }
    Move-Item -LiteralPath $Dest -Destination $backup
    Write-Host "BACKUP : $backup" -ForegroundColor Yellow
} else {
    Write-Host "BACKUP : none (no existing install -- first deploy)" -ForegroundColor Yellow
    $backup = $null
}

# ---------------------------------------------------------------- stage, install, or roll back
$stage = Join-Path $env:TEMP ('Facteur-deploy-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
$installed = $false
try {
    Expand-Archive -LiteralPath $Zip -DestinationPath $stage -Force
    $src = Join-Path $stage 'Facteur'
    $stageToc = Join-Path $src 'Facteur.toc'
    if (-not (Test-Path -LiteralPath $stageToc)) { throw "staged zip has no Facteur/Facteur.toc" }
    $sm = [regex]::Match((Get-Content -LiteralPath $stageToc -Raw), '(?m)^## Version:\s*(\S+)')
    if (-not $sm.Success -or $sm.Groups[1].Value -ne $newVer) { throw "staged version does not match the zip toc" }
    if (-not (Test-Path -LiteralPath $Addons)) { New-Item -ItemType Directory -Force -Path $Addons | Out-Null }
    Move-Item -LiteralPath $src -Destination $Dest
    $installed = $true
} catch {
    Write-Host "DEPLOY ERROR: $($_.Exception.Message)" -ForegroundColor Red
    if (Test-Path -LiteralPath $Dest) {
        $failed = Join-Path $BackupRoot ("Facteur-failed-$stamp")
        Move-Item -LiteralPath $Dest -Destination $failed -Force
        Write-Host "PARTIAL INSTALL KEPT AT: $failed" -ForegroundColor Yellow
    }
    if ($backup -and (Test-Path -LiteralPath $backup)) {
        Move-Item -LiteralPath $backup -Destination $Dest
        Write-Host "ROLLED BACK the previous install from $backup" -ForegroundColor Yellow
        $backup = $null
    }
    Fail "nothing was lost; see the paths above"
} finally {
    # only our own temp staging directory is removed -- never anything under _forever_
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
}

# ---------------------------------------------------------------- verify the mirror
$it = Get-Content -LiteralPath (Join-Path $Dest 'Facteur.toc') -Raw
$im = [regex]::Match($it, '(?m)^## Version:\s*(\S+)')
if (-not $im.Success -or $im.Groups[1].Value -ne $newVer) { Fail "installed toc does not read $newVer" }
$core = Join-Path $Dest 'Core\Core.lua'
if (Test-Path -LiteralPath $core) {
    $cm = [regex]::Match((Get-Content -LiteralPath $core -Raw), 'ns\.version\s*=\s*"([^"]+)"')
    if (-not $cm.Success -or $cm.Groups[1].Value -ne $newVer) { Fail "Core/Core.lua ns.version does not match $newVer" }
}
$zipFiles = @($names | Where-Object { -not $_.EndsWith('/') } |
    ForEach-Object { (($_ -replace '\\', '/')).Substring('Facteur/'.Length) } | Sort-Object)
$instFiles = @(Get-ChildItem -LiteralPath $Dest -Recurse -File |
    Where-Object { $_.Name -notmatch '(?i)\.bak' } |
    ForEach-Object { $_.FullName.Substring($Dest.Length + 1).Replace('\', '/') } | Sort-Object)
$diff = Compare-Object -ReferenceObject $zipFiles -DifferenceObject $instFiles
if ($diff) { Fail "the install does not mirror the zip: $($diff | Out-String)" }

Write-Host ""
Write-Host "OK: Facteur $newVer installed ($($zipFiles.Count) files mirror the zip)" -ForegroundColor Green
Write-Host "    installed toc : ## Version: $($im.Groups[1].Value)"
Write-Host "    backup        : $(if ($backup) { $backup } else { 'none (first deploy)' })"
Write-Host "    now /reload in game, then /fac debug should read: loaded $newVer  toc=$newVer" -ForegroundColor Green
