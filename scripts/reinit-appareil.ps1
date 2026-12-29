# Clean re-initialisation of a LiveSync device from the server (Windows).
# Same behaviour as reinit-appareil.sh: see the comments there.
#
#   powershell -ExecutionPolicy Bypass -File reinit-appareil.ps1 prepare "C:\Users\<moi>\Documents\AIsidian"
#   (open Obsidian, "Overwrite all with remote files", re-enable the sync method)
#   powershell -ExecutionPolicy Bypass -File reinit-appareil.ps1 compare "C:\Users\<moi>\Documents\AIsidian"
param(
  [Parameter(Mandatory = $true, Position = 0)][ValidateSet('prepare', 'compare')][string]$Action,
  [Parameter(Mandatory = $true, Position = 1)][string]$Vault
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$Vault = $Vault.TrimEnd('\', '/')

function Fail([string]$msg) { Write-Host "Erreur : $msg" -ForegroundColor Red; exit 1 }

# Notes and attachments only: settings, trash, git and LiveSync flags are skipped.
function Test-Internal([string]$rel) {
  return $rel -match '^(\.obsidian|\.trash|\.git|\.livesync)[\\/]' -or $rel -match '^(flag_fetch|redflag.*)\.md$' -or $rel -match '(^|[\\/])\.DS_Store$'
}

function Get-RelFiles([string]$root) {
  Get-ChildItem -LiteralPath $root -Recurse -File -Force | ForEach-Object {
    $_.FullName.Substring($root.Length + 1)
  } | Where-Object { -not (Test-Internal $_) } | Sort-Object
}

function Invoke-Prepare {
  if (-not (Test-Path -LiteralPath $Vault -PathType Container)) { Fail "dossier introuvable : $Vault" }
  if (-not (Test-Path -LiteralPath (Join-Path $Vault '.obsidian') -PathType Container)) { Fail "$Vault n'est pas un vault Obsidian (pas de dossier .obsidian)" }
  if ($Vault -match '\.avant-reinit-') { Fail 'ce dossier est déjà une sauvegarde' }
  if (Get-Process -Name 'Obsidian' -ErrorAction SilentlyContinue) { Fail 'Obsidian est ouvert : ferme-le (y compris depuis la zone de notification), puis relance la commande' }

  $backup = "$Vault.avant-reinit-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
  if (Test-Path -LiteralPath $backup) { Fail "$backup existe déjà" }

  Move-Item -LiteralPath $Vault -Destination $backup
  New-Item -ItemType Directory -Path $Vault | Out-Null
  Copy-Item -LiteralPath (Join-Path $backup '.obsidian') -Destination (Join-Path $Vault '.obsidian') -Recurse
  $flag = "Self-hosted LiveSync : réinitialiser la synchronisation de cet appareil depuis le serveur.`nFichier créé par scripts/reinit-appareil.ps1 ; LiveSync le traite au démarrage.`n"
  [System.IO.File]::WriteAllText((Join-Path $Vault 'flag_fetch.md'), $flag, (New-Object System.Text.UTF8Encoding($false)))

  $notes = (Get-ChildItem -LiteralPath $backup -Recurse -File -Filter '*.md' -Force | Where-Object { -not (Test-Internal $_.FullName.Substring($backup.Length + 1)) }).Count
  Write-Host ""
  Write-Host "Ancien vault mis de côté : $backup ($notes notes)"
  Write-Host "Nouveau vault prêt        : $Vault (.obsidian conservé, flag_fetch.md déposé)"
  Write-Host ""
  Write-Host "Étapes suivantes :"
  Write-Host "  1. Ouvre Obsidian sur ce vault. LiveSync propose de récupérer les données du serveur :"
  Write-Host "     choisis « Overwrite all with remote files » et attends la fin."
  Write-Host "  2. Réactive la synchronisation automatique (désactivée par le Fetch) :"
  Write-Host "     Self-hosted LiveSync > Sync Settings > Synchronization Method : LiveSync."
  Write-Host "  3. Si cet appareil utilisait le Hidden File Sync (plugins, thèmes) :"
  Write-Host "     Sync Settings > Enable Hidden File Sync > Fetch."
  Write-Host "  4. Vérifie qu'aucune note unique n'a été perdue :"
  Write-Host "       powershell -ExecutionPolicy Bypass -File `"$PSCommandPath`" compare `"$Vault`""
}

function Invoke-Compare {
  if (-not (Test-Path -LiteralPath $Vault -PathType Container)) { Fail "dossier introuvable : $Vault" }
  $parent = Split-Path -Parent $Vault
  $leaf = Split-Path -Leaf $Vault
  $backupItem = Get-ChildItem -LiteralPath $parent -Directory | Where-Object { $_.Name.StartsWith("$leaf.avant-reinit-") } | Sort-Object Name | Select-Object -Last 1
  if (-not $backupItem) { Fail "aucune sauvegarde $Vault.avant-reinit-* trouvée" }
  $backup = $backupItem.FullName
  if (Test-Path -LiteralPath (Join-Path $Vault 'flag_fetch.md')) { Write-Host "Attention : flag_fetch.md est encore présent, le Fetch n'a peut-être pas eu lieu (ouvre Obsidian d'abord)." -ForegroundColor Yellow }

  # Index of the new vault by file name, to recognise notes moved elsewhere.
  $index = @{}
  foreach ($rel in Get-RelFiles $Vault) {
    $name = Split-Path -Leaf $rel
    if (-not $index.ContainsKey($name)) { $index[$name] = $rel }
  }

  $same = @(); $diff = @(); $moved = @(); $only = @()
  foreach ($rel in Get-RelFiles $backup) {
    $old = Join-Path $backup $rel
    $new = Join-Path $Vault $rel
    if (Test-Path -LiteralPath $new -PathType Leaf) {
      if ((Get-FileHash -LiteralPath $old).Hash -eq (Get-FileHash -LiteralPath $new).Hash) { $same += $rel } else { $diff += $rel }
    } else {
      $name = Split-Path -Leaf $rel
      if ($index.ContainsKey($name)) { $moved += "$rel  ->  $($index[$name])" } else { $only += $rel }
    }
  }

  Write-Host "Comparaison : $backup  ->  $Vault"
  Write-Host ""
  Write-Host "Identiques au serveur                 : $($same.Count)"
  Write-Host "Copies périmées (note rangée ailleurs) : $($moved.Count)"
  $moved | ForEach-Object { Write-Host "    $_" }
  Write-Host "Contenu différent du serveur          : $($diff.Count)"
  $diff | ForEach-Object { Write-Host "    $_" -ForegroundColor Yellow }
  Write-Host "UNIQUEMENT dans l'ancien vault        : $($only.Count)"
  $only | ForEach-Object { Write-Host "    $_" -ForegroundColor Yellow }
  Write-Host ""
  if ($only.Count -gt 0 -or $diff.Count -gt 0) {
    Write-Host "À vérifier : les fichiers « UNIQUEMENT » et « différents » viennent de cet appareil."
    Write-Host "Recopie ceux à garder dans le vault (par exemple dans 00-Inbox) : LiveSync les enverra."
  } else {
    Write-Host "Rien d'unique dans l'ancien vault : la sauvegarde peut être supprimée."
  }
  Write-Host "Sauvegarde conservée : $backup"
}

if ($Action -eq 'prepare') { Invoke-Prepare } else { Invoke-Compare }
