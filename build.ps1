param([string]$LazarusDir = 'D:\lazarus', [switch]$Test, [string]$OutputDir = '')
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    $compilerBin = Join-Path $LazarusDir 'fpc\3.2.2\bin\x86_64-win64'
    $buildArgs = @('--build-all', '--no-write-project')
    if ($OutputDir) {
        $resolvedOutput = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot $OutputDir))
        New-Item -ItemType Directory -Force -Path $resolvedOutput | Out-Null
        $buildArgs += ('--opt=-o' + (Join-Path $resolvedOutput 'DomainDns.exe'))
    }
    & (Join-Path $LazarusDir 'lazbuild.exe') @buildArgs 'DomainDns.lpi'
    if ($LASTEXITCODE -ne 0) { throw 'Lazarus build failed.' }
    if ($Test) {
        New-Item -ItemType Directory -Force -Path 'tests\lib' | Out-Null
        & (Join-Path $compilerBin 'fpc.exe') '-Mobjfpc' '-Sh' '-Fu.' '-FUtests\lib' '-FEtests' '-gl' '-Cr' '-Co' 'tests\core_tests.pas'
        if ($LASTEXITCODE -ne 0) { throw 'Test compilation failed.' }
        & '.\tests\core_tests.exe'
        if ($LASTEXITCODE -ne 0) { throw 'Tests failed.' }
    }
} finally { Pop-Location }
