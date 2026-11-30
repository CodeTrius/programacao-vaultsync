<#
.SYNOPSIS
Compila o VaultSync para Windows e publica em dist/, com a configuração de
sincronização embutida.

.DESCRIPTION
A URL e a chave do Supabase entram por `String.fromEnvironment`, ou seja, em
tempo de compilação. Um `flutter build` sem `--dart-define-from-file` gera um
binário que abre normalmente mas com a sincronização desligada, sem erro visível
— é uma falha silenciosa fácil de cometer à mão. Este script sempre passa o
arquivo e confere que os valores chegaram ao binário antes de publicar.

A cópia para dist/ é sobreposta, nunca espelhada, para preservar
`native-messaging\` — os manifestos apontados pelo registro do navegador.
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$ConfigurationFile = (Join-Path $PSScriptRoot '../supabase.local.json'),
    [string]$Destination = (Join-Path $PSScriptRoot '../dist/VaultSync-Windows-x64'),
    [switch]$SkipTests
)
$ErrorActionPreference = 'Stop'

# O flutter.bat escreve avisos inofensivos em stderr (Nuget, telemetria). Sob
# ErrorActionPreference=Stop isso abortaria o script, então as chamadas nativas
# rodam com Continue e o veredito vem de $LASTEXITCODE.
function Invoke-Native {
    param([string]$Path, [string[]]$Arguments)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & $Path @Arguments } finally { $ErrorActionPreference = $previous }
}

$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$flutter = Join-Path $env:USERPROFILE 'flutter\bin\flutter.bat'
if (-not (Test-Path -LiteralPath $flutter)) {
    $flutter = (Get-Command flutter -ErrorAction SilentlyContinue).Source
}
if (-not $flutter) { throw 'Flutter não encontrado. Ajuste o PATH ou instale o SDK.' }

if (-not (Test-Path -LiteralPath $ConfigurationFile)) {
    throw "Configuração ausente: $ConfigurationFile. Copie supabase.example.json e preencha."
}
$configuration = Get-Content -LiteralPath $ConfigurationFile -Raw | ConvertFrom-Json
foreach ($name in @('SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY')) {
    if ([string]::IsNullOrWhiteSpace($configuration.$name)) {
        throw "Campo vazio em ${ConfigurationFile}: $name"
    }
}

Push-Location $projectRoot
try {
    if (-not $SkipTests) {
        Write-Host 'Rodando a suíte de testes…' -ForegroundColor Cyan
        Invoke-Native $flutter @('test')
        if ($LASTEXITCODE -ne 0) { throw 'Testes falharam; nada foi publicado.' }
    }

    Write-Host 'Compilando release do Windows…' -ForegroundColor Cyan
    Invoke-Native $flutter @('build', 'windows', '--release', "--dart-define-from-file=$ConfigurationFile")
    if ($LASTEXITCODE -ne 0) { throw 'Build falhou.' }

    $release = Join-Path $projectRoot 'build\windows\x64\runner\Release'
    $payload = Join-Path $release 'data\app.so'
    if (-not (Test-Path -LiteralPath $payload)) { throw "Payload ausente: $payload" }

    # A checagem que motiva este script: sem ela, um binário sem configuração
    # passa despercebido até alguém notar que a sincronização sumiu.
    $text = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($payload))
    if (-not $text.Contains($configuration.SUPABASE_URL)) {
        throw 'A URL do Supabase não entrou no binário. A sincronização ficaria desligada.'
    }
    Write-Host 'Configuração de sincronização confirmada no binário.' -ForegroundColor Green

    if ($PSCmdlet.ShouldProcess($Destination, 'Publicar build')) {
        New-Item -ItemType Directory -Path $Destination -Force | Out-Null
        Copy-Item -Path (Join-Path $release '*') -Destination $Destination -Recurse -Force
        $manifests = Join-Path $Destination 'native-messaging'
        $kept = if (Test-Path -LiteralPath $manifests) { @(Get-ChildItem $manifests).Count } else { 0 }
        Write-Host "Publicado em $Destination (manifestos preservados: $kept)" -ForegroundColor Green
        if ($kept -eq 0) {
            Write-Warning 'Sem manifestos de Native Messaging. Rode scripts/Install-BrowserIntegration.ps1.'
        }
    }
}
finally {
    Pop-Location
}
