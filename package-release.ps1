param([string]$Version = '1.1.1', [string]$LazarusDir = 'D:\lazarus')
$ErrorActionPreference = 'Stop'
if ($Version -notmatch '^\d+\.\d+\.\d+([-.][0-9A-Za-z.-]+)?$') { throw 'Invalid release version.' }
Push-Location $PSScriptRoot
try {
    .\build.ps1 -LazarusDir $LazarusDir -OutputDir 'dist\build' -Test
    $projectName = 'DomainDns'
    $releaseDir = Join-Path $PSScriptRoot ('dist\v' + $Version)
    $stageDir = Join-Path $releaseDir ('package-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $stageDir | Out-Null
    $binaryName = $projectName + '.exe'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'dist\build\DomainDns.exe') -Destination (Join-Path $stageDir $binaryName)
    foreach ($docName in @('README.md', 'README.en.md', 'RELEASE_NOTES.md', 'LICENSE')) {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $docName) -Destination $stageDir
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'docs') -Destination $stageDir -Recurse
    $exeHash = (Get-FileHash -LiteralPath (Join-Path $stageDir $binaryName) -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-Content -LiteralPath (Join-Path $stageDir 'SHA256SUMS.txt') -Value ($exeHash + '  ' + $binaryName) -Encoding ascii
    $zipName = $projectName + '-v' + $Version + '-windows-x64.zip'
    $zipPath = Join-Path $releaseDir $zipName
    Compress-Archive -Path (Join-Path $stageDir '*') -DestinationPath $zipPath -CompressionLevel Optimal -Force
    Copy-Item -LiteralPath (Join-Path $stageDir $binaryName) -Destination (Join-Path $releaseDir $binaryName) -Force
    $zipHash = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-Content -LiteralPath (Join-Path $releaseDir 'SHA256SUMS.txt') -Value @(
        ($exeHash + '  ' + $binaryName), ($zipHash + '  ' + $zipName)
    ) -Encoding ascii
    Write-Output ('Release files: ' + $releaseDir)
} finally { Pop-Location }
