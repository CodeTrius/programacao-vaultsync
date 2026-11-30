[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory = $true)][string]$ApplicationDirectory
)
$ErrorActionPreference = 'Stop'
$taskApplicationDirectory = (Resolve-Path -LiteralPath $ApplicationDirectory).Path
$taskExecutable = Join-Path $taskApplicationDirectory 'vaultsync.exe'
if (-not (Test-Path -LiteralPath $taskExecutable -PathType Leaf)) { throw 'vaultsync.exe não encontrado.' }
# The wire protocol is versioned in the payload, so pin a floor rather than one build.
$taskMinimumVersion = [version]'0.6.0'
$taskVersionText = (Get-Item -LiteralPath $taskExecutable).VersionInfo.ProductVersion
$taskVersion = (($taskVersionText -split '[+-]')[0]) -as [version]
if ($null -eq $taskVersion -or $taskVersion -lt $taskMinimumVersion) {
    throw "Esta integração requer o executável VaultSync $taskMinimumVersion ou superior (encontrado: $taskVersionText)."
}
$taskIdentityPath = Join-Path $PSScriptRoot '../browser-extension/identity.json'
$taskIdentity = Get-Content -LiteralPath $taskIdentityPath -Raw | ConvertFrom-Json
$taskManifestDirectory = Join-Path $taskApplicationDirectory 'native-messaging'
if ($PSCmdlet.ShouldProcess($taskManifestDirectory, 'Registrar integração VaultSync somente para o usuário atual')) {
    New-Item -ItemType Directory -Path $taskManifestDirectory -Force | Out-Null
    $taskChromium = Join-Path $taskManifestDirectory 'com.vaultsync.browser.chromium.json'
    $taskFirefox = Join-Path $taskManifestDirectory 'com.vaultsync.browser.firefox.json'
    $taskBase = @{ name = 'com.vaultsync.browser'; description = 'VaultSync browser integration'; path = $taskExecutable; type = 'stdio' }
    $taskChromeManifest = $taskBase.Clone()
    $taskChromeManifest.allowed_origins = @("chrome-extension://$($taskIdentity.id)/")
    $taskFirefoxManifest = $taskBase.Clone()
    $taskFirefoxManifest.allowed_extensions = @($taskIdentity.firefox)
    $taskEncoding = [System.Text.UTF8Encoding]::new($false)
    [System.IO.File]::WriteAllText($taskChromium, ($taskChromeManifest | ConvertTo-Json -Depth 4), $taskEncoding)
    [System.IO.File]::WriteAllText($taskFirefox, ($taskFirefoxManifest | ConvertTo-Json -Depth 4), $taskEncoding)
    # Both registry views avoid stale 32-bit registration shadowing the 64-bit host.
    foreach ($taskView in @([Microsoft.Win32.RegistryView]::Registry32, [Microsoft.Win32.RegistryView]::Registry64)) {
        $taskRoot = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::CurrentUser, $taskView)
        try {
            foreach ($taskBrowser in @('Google\Chrome', 'Microsoft\Edge', 'Mozilla')) {
                $taskKey = $taskRoot.CreateSubKey("Software\$taskBrowser\NativeMessagingHosts\com.vaultsync.browser")
                try { $taskKey.SetValue('', $(if ($taskBrowser -eq 'Mozilla') { $taskFirefox } else { $taskChromium }), [Microsoft.Win32.RegistryValueKind]::String) }
                finally { $taskKey.Dispose() }
            }
        } finally { $taskRoot.Dispose() }
    }
    # A machine-wide registration would point every account at this user-writable path.
    $taskStale = @()
    foreach ($taskView in @([Microsoft.Win32.RegistryView]::Registry32, [Microsoft.Win32.RegistryView]::Registry64)) {
        $taskMachine = [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]::LocalMachine, $taskView)
        try {
            foreach ($taskBrowser in @('Google\Chrome', 'Microsoft\Edge', 'Mozilla')) {
                $taskHosts = "Software\$taskBrowser\NativeMessagingHosts"
                $taskProbe = $taskMachine.OpenSubKey("$taskHosts\com.vaultsync.browser")
                if ($null -eq $taskProbe) { continue }
                $taskProbe.Dispose()
                try {
                    $taskParent = $taskMachine.OpenSubKey($taskHosts, $true)
                    try { $taskParent.DeleteSubKeyTree('com.vaultsync.browser') } finally { $taskParent.Dispose() }
                    Write-Output "Registro obsoleto removido: HKLM\$taskHosts\com.vaultsync.browser ($taskView)"
                } catch {
                    $taskStale += "HKLM\$taskHosts\com.vaultsync.browser ($taskView)"
                }
            }
        } finally { $taskMachine.Dispose() }
    }
    if ($taskStale.Count -gt 0) {
        Write-Warning "Registro de máquina não removido (requer administrador). Remova em um PowerShell elevado: $($taskStale -join '; ')"
    }
    Write-Output "Integração registrada para Chrome, Edge e Firefox: $taskExecutable"
    Write-Output 'A extensão ainda precisa ser carregada pelo usuário em cada navegador. Nenhuma configuração de segurança foi desativada.'
}
