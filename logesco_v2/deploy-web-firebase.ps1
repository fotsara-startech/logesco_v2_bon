# Compile la version web de LOGESCO pour un client et la publie sur son site Firebase Hosting.
# Usage : .\deploy-web-firebase.ps1 -Client amadou
#         .\deploy-web-firebase.ps1 -Client issa
# Ajouter un client : une ligne dans $clients, une entree dans firebase.json et `firebase hosting:sites:create <site> --project logesco-web`.
param(
    [Parameter(Mandatory = $true)][string]$Client,
    [switch]$SansDeploiement
)

$clients = @{
    'amadou' = @{ Site = 'logesco-amadou'; Api = 'https://logesco-amadou.onrender.com/api/v1' }
    'issa'   = @{ Site = 'logesco-issa';   Api = 'https://logesco-issa.onrender.com/api/v1' }
}
if (-not $clients.ContainsKey($Client)) { throw "Client inconnu '$Client'. Disponibles : $($clients.Keys -join ', ')" }
$c = $clients[$Client]

Set-Location $PSScriptRoot
Write-Host "Build web '$Client' -> $($c.Api)" -ForegroundColor Cyan
flutter build web --release "--dart-define=BASE_URL=$($c.Api)" "--dart-define=IS_CLIENT_MODE=false" "--dart-define=ENABLE_LICENSE_CONTROL=false"
if ($LASTEXITCODE -ne 0) { throw 'flutter build web a echoue' }

# Chaque client a son dossier : un build ne ecrase pas celui d'un autre
$sortie = "build\clients\$Client"
if (Test-Path $sortie) { Remove-Item -Recurse -Force $sortie }
New-Item -ItemType Directory -Force $sortie | Out-Null
Copy-Item -Recurse -Force "build\web\*" $sortie

if ($SansDeploiement) { Write-Host "Build pret dans $sortie (deploiement saute)" -ForegroundColor Yellow; return }
firebase deploy --only "hosting:$($c.Site)" --project logesco-web
if ($LASTEXITCODE -ne 0) { throw 'firebase deploy a echoue' }
Write-Host "Publie : https://$($c.Site).web.app" -ForegroundColor Green
