# Self-hosted LiveSync

Tous les appareils, y compris le serveur, sont des clients LiveSync de la même base CouchDB. CouchDB ne voit que des données chiffrées (E2EE) avec des chemins obfusqués.

## 1. Premier appareil (PC)

1. Crée un **vault vide**, installe le plugin *Self-hosted LiveSync*.
2. Assistant de configuration, serveur CouchDB :
   - URI : `https://couch.example.com`
   - Utilisateur / mot de passe : `COUCHDB_SYNC_USER` / `COUCHDB_SYNC_PASSWORD`
   - Base : `COUCHDB_DATABASE`
   - *Custom headers* : `CF-Access-Client-Id: …` et `CF-Access-Client-Secret: …` (une par ligne)
3. Active **End-to-End Encryption** (passphrase longue, dans Vaultwarden) et **Path Obfuscation**.
4. Lance la synchronisation (vault vide → base initialisée), puis *Copy setup URI* (protégé par une phrase de passe) pour les autres appareils.

Réglages de plugins (Customization Sync / Hidden File Sync) : seulement une fois la synchronisation des notes stable, en excluant les plugins desktop seulement sur iOS.

## 2. Client headless (serveur)

L'image officielle `ghcr.io/vrtmrz/livesync-cli` garde son état dans le volume `livesync-state` (`/data`) et synchronise le volume `vault` (`/vault`) en continu (`daemon`).

```bash
docker compose stop livesync
# 1. Réglages à partir du Setup URI (la phrase de passe du Setup URI est lue sur l'entrée standard)
docker compose run --rm livesync init-settings /data/.livesync/settings.json
printf '%s\n' "$SETUP_URI_PASSPHRASE" | docker compose run --rm -T livesync setup "$SETUP_URI"
```

Le serveur est sur le même réseau Docker que CouchDB : passe-le en accès direct, sans le tunnel ni Access :

```bash
docker compose run --rm --entrypoint node livesync -e '
const f="/data/.livesync/settings.json", fs=require("fs"), s=JSON.parse(fs.readFileSync(f));
s.couchDB_URI="http://couchdb:5984"; s.couchDB_CustomHeaders=""; fs.writeFileSync(f, JSON.stringify(s,null,2));'
```

Vérifie dans `settings.json` : `encrypt: true`, `usePathObfuscation: true`, la passphrase E2EE présente (elle est nécessaire au serveur pour écrire des fichiers en clair dans `vault/` ; risque accepté).

```bash
# 2. Récupère l'état de la base dans vault/, puis démarre le daemon
docker compose run --rm livesync --vault /vault fetch --force
scripts/install-vault-template.sh
docker compose up -d livesync
docker compose logs -f livesync
```

`.livesync/ignore` (installé par le template) exclut `.git/` de la synchronisation : l'historique git du serveur ne quitte jamais le serveur.

### Variante : le serveur initialise la base

Si le vault de référence est celui du serveur (vault neuf avec `scripts/install-vault-template.sh`), le serveur crée la base avec `rebuild`. **`rebuild` supprime et recrée la base : il faut le compte admin CouchDB**, l'utilisateur LiveSync n'étant administrateur que de sa base. Ensuite, `couchdb-init` remet les droits de l'utilisateur LiveSync sur la base recréée.

```bash
docker compose stop livesync
docker compose run --rm livesync init-settings /data/.livesync/settings.json
# Réglages : URI http://couchdb:5984, compte ADMIN pour le rebuild, base, E2EE, obfuscation
docker compose run --rm -e U="$COUCHDB_ADMIN_USER" -e P="$COUCHDB_ADMIN_PASSWORD" -e D="$COUCHDB_DATABASE" -e K="$E2EE_PASSPHRASE" \
  --entrypoint node livesync -e '
const f="/data/.livesync/settings.json",fs=require("fs"),s=JSON.parse(fs.readFileSync(f)),e=process.env;
Object.assign(s,{couchDB_URI:"http://couchdb:5984",couchDB_USER:e.U,couchDB_PASSWORD:e.P,couchDB_DBNAME:e.D,
encrypt:true,passphrase:e.K,usePathObfuscation:true,liveSync:true,isConfigured:true});fs.writeFileSync(f,JSON.stringify(s,null,2));'
scripts/install-vault-template.sh
docker compose run --rm livesync --vault /vault rebuild --force
docker compose run --rm couchdb-init
# Retour sur l'utilisateur LiveSync dédié
docker compose run --rm -e U="$COUCHDB_SYNC_USER" -e P="$COUCHDB_SYNC_PASSWORD" --entrypoint node livesync -e '
const f="/data/.livesync/settings.json",fs=require("fs"),s=JSON.parse(fs.readFileSync(f));
Object.assign(s,{couchDB_USER:process.env.U,couchDB_PASSWORD:process.env.P});fs.writeFileSync(f,JSON.stringify(s,null,2));'
docker compose up -d livesync
```

Les appareils se branchent ensuite avec la même passphrase et l'obfuscation activée, et choisissent de **récupérer depuis le serveur** (fetch).

Si un `rebuild` est interrompu, le client refuse de démarrer (`Reconstruction recovery is required`) : relance le même `rebuild --force`.

## 3. Autres appareils

Windows, iPhone, WSL : vault vide + plugin + *Use setup URI*. Sur iOS, vérifier que les en-têtes Access sont bien envoyés (phase 1).

## 4. Repli : Obsidian en conteneur

Si livesync-cli ne passe pas la phase 1 (E2EE, obfuscation ou écriture bidirectionnelle peu fiable) :

```bash
docker compose stop livesync
docker compose --profile fallback up -d obsidian-fallback
```

Interface web sur `http://<hôte>:3000` (LAN uniquement) : ouvre le dossier `/vault` comme vault, installe LiveSync avec le Setup URI. Décision à consigner dans [phase-1.md](phase-1.md).

## 5. Points d'attention

- Les suppressions se répliquent sur tous les appareils : git et Restic sont les filets de sécurité.
- Surveille la taille de CouchDB et du vault (pièces jointes) : voir [supervision.md](supervision.md).
- Après une restauration de CouchDB, chaque appareil doit être réinitialisé depuis le serveur (sinon il renverrait des données plus récentes) : utilise la [méthode propre](#7-réinitialiser-un-appareil-méthode-propre).

## 6. Plugins, thèmes et réglages (Hidden File Sync)

Le Hidden File Sync synchronise automatiquement le dossier `.obsidian` (plugins, thèmes, snippets CSS, réglages) entre les appareils. À n'activer qu'une fois la synchronisation des notes stable partout.

**Règles**

- Ne pas activer en même temps *Customisation Sync* sur les mêmes fichiers (la documentation de LiveSync le déconseille).
- Le client du serveur désactive cette fonction : plugins et thèmes restent dans CouchDB (chiffrés, sauvegardés par le dump horaire), pas dans le vault du serveur, ni dans git, ni dans l'interface web.
- Synchroniser des plugins, c'est diffuser du code à tous les appareils. Le chiffrement de bout en bout empêche quiconque sans la passphrase d'en injecter ; relis les plugins qui stockent des identifiants dans leurs réglages.
- Un *Rebuild* ou un *Fetch* désactive de nouveau la fonction : il faut la réinitialiser volontairement (*Fetch* sur l'appareil).

**Motifs, identiques sur tous les appareils** (*General Settings → Extra menus → Advanced features*, puis *Selector → Hidden Files*)

| Réglage | Valeur |
| --- | --- |
| Target patterns | `^\.obsidian(?:$\|/)` |
| Ignore patterns | *Add default patterns → Cross-platform* : exclut `workspace*.json` (disposition propre à chaque appareil), `.git`, `node_modules` et les réglages de LiveSync lui-même (identifiants CouchDB, passphrase) |
| Overwrite patterns | vide |

**Mise en place**

1. Copie de sécurité du dossier `.obsidian` de chaque appareil.
2. Appareil de référence (celui dont les plugins et le thème font foi) : *Sync Settings → Hidden Files → Enable Hidden File Sync* → **Overwrite**. Laisser finir le scan, redémarrer Obsidian.
3. Chaque autre appareil, un par un : mêmes motifs, *Enable Hidden File Sync* → **Fetch** (jamais *Overwrite*), redémarrer, vérifier que plugins et thème sont arrivés avant de passer au suivant. L'iPhone en dernier : Obsidian mobile ignore les plugins réservés au desktop.

Côté serveur, le nombre de fichiers synchronisés par cette fonction (identifiants `i:` dans CouchDB) doit passer de 0 à plusieurs centaines après l'*Overwrite* :

```bash
read -rs -p "Mot de passe admin CouchDB : " P && echo
printf '%s' "$P" | sudo docker exec -i aisidian-couchdb-1 sh -c 'P=$(cat); curl -s -u "admin:$P" "http://127.0.0.1:5984/obsidian/_all_docs?startkey=%22i:%22&endkey=%22i;%22"' | grep -c '"id":"i:'
unset P
```

## 7. Réinitialiser un appareil (méthode propre)

À utiliser quand un appareil est désaligné : réplication figée (« une réplication est déjà en cours »), compteur `↓` bloqué, notes déplacées qui restent à leur ancien emplacement, doublons.

**Ne pas** faire *Reset synchronisation on this device* sur un vault rempli : un *Fetch* **conserve les fichiers locaux qui n'existent plus sur le serveur**. Les notes rangées ailleurs entre-temps réapparaissent alors en double à leur ancien emplacement, et l'option « Compare time and take newer » peut même les renvoyer au serveur. LiveSync recommande de récupérer dans un vault vide, ce que font les scripts `scripts/reinit-appareil.sh` (Linux, macOS, WSL) et `scripts/reinit-appareil.ps1` (Windows).

1. **Fermer Obsidian** sur l'appareil (y compris depuis la zone de notification).
2. **Préparer** : l'ancien vault est mis de côté (`<vault>.avant-reinit-<date>`), un vault vide est recréé avec le seul dossier `.obsidian` (plugins, thème et réglages LiveSync conservés, rien à reconfigurer), et `flag_fetch.md` est déposé : au démarrage, LiveSync reconstruit tout depuis le serveur **avant** de toucher aux fichiers.

   ```bash
   scripts/reinit-appareil.sh prepare ~/Documents/AIsidian
   ```

   ```powershell
   powershell -ExecutionPolicy Bypass -File scripts\reinit-appareil.ps1 prepare "C:\Users\<moi>\Documents\AIsidian"
   ```

   Sous Windows, la version sh fonctionne aussi depuis WSL sur le même dossier (`/mnt/c/Users/<moi>/Documents/AIsidian`).
3. **Ouvrir Obsidian** : choisir **Overwrite all with remote files**, attendre la fin.
4. **Réactiver la synchronisation automatique**, que le *Fetch* désactive : *Sync Settings → Synchronization Method : LiveSync*. Puis, si l'appareil l'utilisait, *Enable Hidden File Sync* → **Fetch**.
5. **Comparer** l'ancien et le nouveau vault :

   ```bash
   scripts/reinit-appareil.sh compare ~/Documents/AIsidian
   ```

   Le rapport classe chaque fichier de l'ancien vault : identique au serveur, **copie périmée** (la même note existe ailleurs, à son nouvel emplacement), **contenu différent** ou **uniquement dans l'ancien vault**. Recopier dans le vault ce qui doit être gardé des deux dernières catégories (LiveSync l'enverra), puis supprimer la sauvegarde.

## 8. Versions et appareils

- **Même version de LiveSync partout.** Des versions trop éloignées peuvent figer une réplication. Obsidian le signale (« Newer / Older Self-hosted LiveSync versions detected », *Review devices*).
- **Le client du serveur aussi** : fixe `LIVESYNC_CLI_TAG` sur une version précise dans les variables de la stack, et mets-la à jour en même temps que les appareils (*Update the stack* avec *Re-pull image*), puis vérifie `sudo docker logs --tail 5 aisidian-livesync-1` (`LiveSync active`).
- **Un nom par appareil** : *Device name* dans les réglages de LiveSync (`laptop`, `tour`, `wsl`, `iphone`…), unique.
- **Voir les appareils connus de la base**, depuis le serveur :

  ```bash
  scripts/livesync-appareils.sh
  ```

  Affiche le nom, la plateforme, la version, le début de la dernière session de synchronisation (pas la dernière activité) et si l'appareil a accepté la configuration actuelle. Chaque réinstallation ou réinitialisation crée une nouvelle entrée : les anciennes sont sans effet, et *Forget device record* (liste des appareils dans LiveSync) les retire. Le mode choisi lors de l'activation du Hidden File Sync (*Overwrite* / *Fetch*) n'est enregistré nulle part : il se vérifie sur l'appareil.

