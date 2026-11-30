$ErrorActionPreference = 'Stop'

$extensionRoot = $PSScriptRoot
$projectRoot = Split-Path -Parent $extensionRoot
$distRoot = Join-Path $projectRoot 'dist'
$firefoxBuild = Join-Path $distRoot 'browser-extension\firefox'
# The build is the single source of truth: a stale literal would silently misname the packages.
$manifestPath = Join-Path $firefoxBuild 'manifest.json'
if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
    throw "Manifesto compilado ausente: $manifestPath. Execute npm run build primeiro."
}
$version = (Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json).version
if ($version -notmatch '^[0-9]+(\.[0-9]+){1,3}$') {
    throw "Versao invalida no manifesto compilado: '$version'."
}
$uploadZip = Join-Path $distRoot "VaultSync-Firefox-$version-AMO-upload.zip"
$sourceZip = Join-Path $distRoot "VaultSync-Firefox-$version-source.zip"

$uploadItems = @(
    'manifest.json',
    'background.js',
    'content.js',
    'autosave.js',
    'popup.html',
    'popup.css',
    'popup.js'
)

$sourceItems = @(
    (Join-Path $extensionRoot 'src'),
    (Join-Path $extensionRoot 'tests'),
    (Join-Path $extensionRoot 'build.mjs'),
    (Join-Path $extensionRoot 'package.json'),
    (Join-Path $extensionRoot 'package-lock.json'),
    (Join-Path $extensionRoot 'identity.json'),
    (Join-Path $extensionRoot 'README.md'),
    (Join-Path $extensionRoot 'AMO-REVIEW-NOTES.md'),
    (Join-Path $extensionRoot 'PRIVACY.md'),
    (Join-Path $extensionRoot 'test-native-host.mjs')
)

foreach ($name in $uploadItems) {
    $path = Join-Path $firefoxBuild $name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Arquivo compilado ausente: $path. Execute npm run build primeiro."
    }
}

foreach ($path in $sourceItems) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Arquivo de codigo-fonte ausente: $path"
    }
}

New-Item -ItemType Directory -Path $distRoot -Force | Out-Null
Compress-Archive -LiteralPath ($uploadItems | ForEach-Object { Join-Path $firefoxBuild $_ }) `
    -DestinationPath $uploadZip -CompressionLevel Optimal -Force
Compress-Archive -LiteralPath $sourceItems -DestinationPath $sourceZip `
    -CompressionLevel Optimal -Force

Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [System.IO.Compression.ZipFile]::OpenRead($uploadZip)
try {
    $entries = @($archive.Entries | ForEach-Object FullName)
}
finally {
    $archive.Dispose()
}

$unexpected = @($entries | Where-Object { $_ -notin $uploadItems })
$missing = @($uploadItems | Where-Object { $_ -notin $entries })
if ($unexpected.Count -gt 0 -or $missing.Count -gt 0) {
    throw "Conteudo inesperado no pacote AMO. Ausentes: $($missing -join ', '); extras: $($unexpected -join ', ')"
}

Get-Item -LiteralPath $uploadZip, $sourceZip | ForEach-Object {
    [PSCustomObject]@{
        File = $_.FullName
        Bytes = $_.Length
        SHA256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
    }
} | Format-List

Write-Host 'Pacotes AMO criados e validados com sucesso.' -ForegroundColor Green
