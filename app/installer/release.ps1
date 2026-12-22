# Builds Satas, signs it and makes the signed setup file. Run it in the "app" folder on Windows:
#   powershell -ExecutionPolicy Bypass -File installer\release.ps1 -Thumbprint <thumbprint of your certificate>
# The certificate must be in the Windows certificate store of this account (a USB key or a cloud program such as
# SimplySign Desktop puts it there). The private key never comes near this folder.
param(
  [string]$Thumbprint,
  [string]$TimestampUrl = 'http://timestamp.digicert.com'
)
$ErrorActionPreference = 'Stop'
$app = Split-Path $PSScriptRoot

function Run([string]$what, [string]$exe, [string[]]$arguments) {
  & $exe @arguments
  if ($LASTEXITCODE -ne 0) { throw "$what did not work (code $LASTEXITCODE)." }
}

$Thumbprint = $Thumbprint -replace '[^0-9A-Fa-f]', ''
if ($Thumbprint.Length -ne 40) {
  Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert | Format-Table Thumbprint, Subject, NotAfter -AutoSize | Out-Host
  throw 'Give -Thumbprint: one of the certificates above. If there are none, see "Sign it" in README.md.'
}

$signtool = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\signtool.exe" -ErrorAction SilentlyContinue |
  Sort-Object { [version]$_.Directory.Parent.Name } | Select-Object -Last 1 -ExpandProperty FullName
if (-not $signtool) { throw 'signtool.exe was not found. Add the Windows SDK in the Visual Studio Installer.' }
$iscc = @("${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe", "$env:ProgramFiles\Inno Setup 6\ISCC.exe", "$env:LOCALAPPDATA\Programs\Inno Setup 6\ISCC.exe") |
  Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $iscc) { throw 'Inno Setup 6 was not found.' }

$sign = @('sign', '/sha1', $Thumbprint, '/fd', 'SHA256', '/tr', $TimestampUrl, '/td', 'SHA256')
$started = Get-Date

Push-Location $app
try {
  Run 'The build' 'flutter' @('build', 'windows', '--release')

  # the program and its libraries, except those that already carry their maker's signature
  $files = @(Get-ChildItem 'build\windows\x64\runner\Release' -Recurse -File | Where-Object { $_.Extension -in '.exe', '.dll' } |
    Where-Object { (Get-AuthenticodeSignature -LiteralPath $_.FullName).Status -ne 'Valid' } | ForEach-Object { $_.FullName })
  if ($files) { Run 'Signing Satas' $signtool ($sign + $files) }

  # Inno Setup signs the setup file and the uninstaller itself; $q is a quote and $f the file
  Run 'Making the setup file' $iscc @('/DSign', ('/Ssatas=$q' + $signtool + '$q ' + ($sign -join ' ') + ' $f'), 'installer\satas.iss')

  $setup = Get-ChildItem 'release\Satas-Setup-*.exe' | Where-Object { $_.LastWriteTime -ge $started } | Sort-Object LastWriteTime | Select-Object -Last 1
  if (-not $setup) { throw 'No new setup file was made.' }
  # the same question Windows asks on other PCs: fails for a certificate that only this PC trusts or nobody does
  Run 'Checking the signature' $signtool @('verify', '/pa', '/tw', 'build\windows\x64\runner\Release\Satas.exe', $setup.FullName)

  Write-Host "`nSigned: $($setup.FullName)`nFor checksums.txt and docs/INSTALL.md:"
  Write-Output "$((Get-FileHash -Algorithm SHA256 -LiteralPath $setup.FullName).Hash.ToLower())  $($setup.Name)"
} finally { Pop-Location }
