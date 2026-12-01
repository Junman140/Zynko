param(
    [Parameter(Mandatory = $true)]
    [string]$Path
)

$ErrorActionPreference = 'Stop'

foreach ($name in @('WINDOWS_SIGNING_CERTIFICATE_BASE64', 'WINDOWS_SIGNING_CERTIFICATE_PASSWORD')) {
    if ([string]::IsNullOrWhiteSpace([Environment]::GetEnvironmentVariable($name))) {
        throw "Required signing environment variable is missing: $name"
    }
}

$certificatePath = Join-Path $env:RUNNER_TEMP 'zynko-windows-signing.pfx'
try {
    $certificateBytes = [Convert]::FromBase64String($env:WINDOWS_SIGNING_CERTIFICATE_BASE64)
    [IO.File]::WriteAllBytes($certificatePath, $certificateBytes)

    $sdkToolsPath = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
    $signTool = Get-ChildItem -Path $sdkToolsPath -Filter signtool.exe -Recurse |
        Where-Object { $_.FullName -match '\\x64\\signtool\.exe$' } |
        Sort-Object -Property FullName -Descending |
        Select-Object -First 1
    if ($null -eq $signTool) {
        throw "signtool.exe was not found under $sdkToolsPath"
    }

    & $signTool.FullName sign /fd SHA256 /tr http://timestamp.digicert.com /td SHA256 `
        /f $certificatePath /p $env:WINDOWS_SIGNING_CERTIFICATE_PASSWORD $Path
    if ($LASTEXITCODE -ne 0) {
        throw "signtool.exe failed with exit code $LASTEXITCODE"
    }
} finally {
    Remove-Item -LiteralPath $certificatePath -Force -ErrorAction SilentlyContinue
}
