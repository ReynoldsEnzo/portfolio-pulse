# Changelog

## v1.10.1 — Courbe TRI / IRR (%) dans les graphiques (Accueil & Performance)

- **Mode TRI / IRR (%) sur les graphiques** : sélecteur 3 modes (**`TTWROR %`** | **`TRI %` / `IRR %` / `IZF %`** | **`Valeur (€)`**) disponible directement sur **Accueil** et **Performance**.
- **Calcul exact du XIRR dans le temps** : résolution XIRR sur les points échantillonnés de la période (correspondance exacte avec le TRI final, amortissement continu sur les 14 premiers jours pour éviter les pics d'annualisation au jour 1), tooltip au doigt et comparaison 2 doigts dédiés.
- **Badge dynamique sur Accueil** : basculer le graphique sur `TRI %` met automatiquement en avant le badge TRI en haut à droite de la carte principale.

---

## v1.10.0 — Traduction complète 100 % FR / EN / DE (592 clés ARB)

- **Internationalisation intégrale** : les 26 écrans, widgets, dialogues, barres de périodes, graphiques, messages de synchronisation, alertes locales, contrôleurs et l'auto-updater sont désormais intégralement traduits en **Français**, **Anglais** et **Allemand** via `AppLocalizations` (`app_fr.arb`, `app_en.arb`, `app_de.arb` — 592 clés synchronisées).
- **Zéro mélange FR/EN/DE** : suppression de toutes les chaînes françaises codées en dur dans l'interface (`lib/features/`, `lib/core/widgets/`, `lib/core/security/`, `lib/state/`), mise à jour dynamique des libellés de périodes (`1A` / `1Y` / `1J`), des types d'opérations (`Achat` / `Buy` / `Kauf`), des formats de dates et des messages d'état Drive/SAF/Updater.
- **Couverture de tests multilingues** : ajout de tests widgets vérifiant le rendu complet en **Anglais** et en **Allemand** sans aucune fuite de texte français.

---

## v1.9.1 — Date personnalisée persistante en 1 tap & Clarté chiffrement AES-256 + Protobuf

- **Date de début personnalisée sauvegardée & raccourci 1 tap** : la date choisie pour le graphique TTWROR (Accueil & Performance) est désormais persistée entre les sessions dans `SharedPreferences` et reste affichée dans la barre de périodes (`📅 JJ/MM/AAAA`). Un tap bascule instantanément dessus sans rouvrir le calendrier ; un second tap quand elle est active (ou un appui long) permet de la modifier.
- **Statut de chiffrement explicite dans Paramètres** : la carte Sécurité indique clairement **`Chiffré en AES-256 + Protobuf`** vs **`Chiffré en AES-256 (XML)`** vs **`Non chiffré`**, avec badge `(actif)` sur le mode en cours et mise en avant du format moderne recommandé **`AES-256 + Protobuf`**.

---

## v1.9.0 — Finition Production (Single-Isolate, WorkManager récurrent, WebDAV HEAD ETag, Sécurité Fintech & i18n)

### Performance & Analytique
- **Zéro double `Isolate.run` & zéro fuite visuelle inter-portefeuilles** : un seul `ref.listen` unifié dans `analytics_providers.dart` supprime les doubles calculs sur mutation, efface immédiatement l'état précédent lors d'un changement de portefeuille, et réutilise `StatementOfAssets` lors d'un changement de période uniquement.

### Android WorkManager & Notifications
- **Planification automatique dès le lancement, le changement de portefeuille et la gestion DCA** via `BackgroundAlertsScheduler` (ne nécessite plus d'ouvrir l'écran Alertes).
- **Récurrence DCA dynamique côté Kotlin** (`startDate` + `intervalMonths` : continue de notifier les mois/trimestres suivants automatiquement), **ouverture de l'app au clic sur une notification** (`PendingIntent`), **textes traduits FR/EN/DE**, **batching CoinGecko** en 1 requête par devise, encodage `%20` des tickers Yahoo et vrai `Result.retry()` sur erreur réseau transitoire (`IOException` / `429` / `5xx`).

### Sync WebDAV, Stockage SAF & Sécurité Fintech
- **WebDAV `PUT` sans `ETag`** : requête `HEAD` automatique (`fetchEtag`) si le serveur renvoie `204` sans ETag + `clearWebdavEtag` pour éviter les boucles de faux conflits `HTTP 412`.
- **Sérialisation complète SAF** : `loadFromEntry` sérialise la mise à jour du cache local via `_enqueueWrite` (zéro race avec `saveClient`), et `saveClient` protège désormais `readSafUri` **et** `writeSafUri` dans le même `try/catch` pour marquer `hasUnsyncedChanges: true` même si le provider SAF est hors ligne.
- **Sécurité renforcée** : ré-authentification biométrique obligatoire pour désactiver le verrouillage biométrique ou retirer le chiffrement AES-256 ; **vrai scrubber PII/secrets** dans `AppLogger.exportAnonymizedText()` (masque URLs, emails, chemins `/data/...`, en-têtes `Authorization` et ISINs).
- **Règles R8 ciblées** (constructeurs réflexifs uniquement, sans désactiver le shrinking de WorkManager/Room) et **support build FOSS / F-Droid** (`-Pfoss=true --dart-define=FOSS_BUILD=true` retirant `REQUEST_INSTALL_PACKAGES`, l'auto-updater GitHub et Google Drive).
- **i18n FR / EN / DE étendue à tous les écrans restants** et nouvelle suite de tests d'intégration bout-en-bout (`v1_9_controller_and_security_test.dart`).

---

## v1.8.1 — Hotfix crash au démarrage Android (R8 / WorkManager RoomDatabase)

- **Correction du crash immédiat au lancement sur Android (`Portfolio Pulse keeps stopping`)** : sous Android Gradle Plugin 9 (mode R8 strict), le constructeur sans argument de `androidx.work.impl.WorkDatabase_Impl` (introduit avec `WorkManager` en `v1.8.0`) était supprimé par R8 avant même l'ouverture de `MainActivity`. Ajout des règles ProGuard/R8 explicites pour `androidx.work.**`, `androidx.room.**`, `androidx.sqlite.**` et `androidx.startup.**` dans `android/app/proguard-rules.pro`.

---

## v1.8.0 — Production Grade (Analytique Isolate, Découpage complet, i18n FR/EN/DE, WorkManager & Zéro bug)

### Correctifs critiques
- **Correction du crash au lancement en allemand (`de_DE`)** : initialisation de `initializeDateFormatting('de_DE')` au démarrage dans `main.dart` + support complet de l'allemand (`app_de.arb`).
- **Android SAF anti-`ESPIPE` & sécurité de conflit** : isolation de `channel.truncate(0)` / `fd.sync()` sur descripteurs non-seekable (Drive/Nextcloud streaming), création automatique d'un backup `.bak` avant tout rechargement SAF externe, remise à zéro propre de `hasUnsyncedChanges` et mise à jour du `format` lors d'un rechargement SAF, et persistance de `hasUnsyncedChanges: true` même si `writeSafUri` échoue hors ligne.
- **Protobuf `LocalDateTime` vs UTC `Instant`** : séparation stricte entre `PTransaction.date` (LocalDateTime) et `updatedAt` (UTC Instant) conforme byte-for-byte à `client.proto`.
- **WebDAV PROPFIND sécurisé** : plafond 10 Mo sur le XML PROPFIND, message explicite sur redirection HTTP `30x` avec vidange de flux, et normalisation/encodage URI des noms de fichiers (plus de double extension `.portfolio.portfolio`).

### Architecture, Performance & Fonctionnalités
- **Analytique asynchrone sur `Isolate.run`** : `statementOfAssetsProvider` et `performanceReportProvider` s'exécutent désormais hors du thread UI avec conservation de l'état précédent (zéro freeze, zéro clignotement) et annulation des calculs obsolètes.
- **Découpage complet des 5 derniers gros fichiers** : `portfolio_xml_codec.dart`, `portfolio_protobuf_codec.dart`, `portfolio_providers.dart`, `dashboard_screen.dart` et `settings_and_sync_screen.dart` modularisés en fichiers dédiés (aucun fichier > 730 lignes dans tout le dépôt).
- **Vraie internationalisation FR / EN / DE** : plus de 100 clés traduites en français, anglais et **allemand (`app_de.arb`)**, sélecteur `Auto / FR / EN / DE` dans Paramètres et écrans principaux câblés sur `AppLocalizations`.
- **Android `WorkManager` en arrière-plan** (`PortfolioPulseBackgroundWorker.kt`) : vérification périodique toutes les 6h (réseau + batterie non faible) des alertes de cours (Yahoo / CoinGecko HTTPS) et rappels DCA avec notifications locales natives même app fermée (cooldown 12h anti-spam).
- **Supply chain & Qualité** : actions GitHub épinglées par commit SHA dans `ci.yml` et `release.yml`, `strict-inference: true` + `cancel_subscriptions: true` dans `analysis_options.yaml`, et suite de tests d'intégration disque/Isolate (`v1_8_integration_test.dart`).

---

## v1.7.0 — Zéro corruption Protobuf/SAF/WebDAV/Drive, Modularisation & Rigueur Dart Strict

### Intégrité Protobuf (`PPPBV1`)
- **Correction du décalage de date (-1 jour à l'ouest d'UTC)** : `_decodeTimestamp` et `_encodeTimestamp` préservent désormais les composants `LocalDateTime` exacts sans décalage de fuseau horaire (identique à `client.proto` de Portfolio Performance Desktop).
- **Transferts espèces multi-devises (`CASH_TRANSFER`)** : décodage et ré-encodage fidèles du montant converti via l'unité `GROSS_VALUE` forex (un virement `1 000 EUR -> 1 080 USD` conserve `1 080 USD` sur le compte cible).
- **Sécurité & lossless complet** : limite stricte à 10 octets sur `_ProtoReader.readVarint()` et préservation des champs inconnus sur `TransactionUnit`, `SecurityEvent`, `LatestSecurityPrice` et `ClassificationAssignment`.

### Android SAF, Google Drive & WebDAV blindés
- **Android SAF anti-écrasement** : vérification SHA-256 avant toute écriture SAF (détecte les modifications PC/Syncthing/Nextcloud avec bandeau de résolution de conflit sur l'Accueil), réécriture SAF lors de `restoreBackup`, repli automatique `"wt"` -> `ParcelFileDescriptor("w")` + `truncate(0)`, remontée d'erreurs native, et plafond streaming **100 Mo** côté JVM (anti-OOM).
- **Résolution de conflit Google Drive *in-place*** : choisir « Prendre Drive (PC) » remplace atomiquement le fichier actif sans créer de doublon, avec gestion complète du mot de passe AES-256 et `try/catch`.
- **WebDAV ETag `412` câblé de bout en bout** : persistance de `webdavHref`/`webdavEtag`, envoi `If-Match`, boîte de dialogue de résolution sur conflit `412`, vidange systématique des flux HTTP (zéro fuite de sockets TCP) et plafond 100 Mo en streaming.

### Analytique, Architecture & Qualité
- **Filtre compte espèces seul corrigé** : `_scopeAccount` convertit désormais `buy`/`sell` hors périmètre en `removal`/`deposit` (zéro faux krach/pic TTWROR sur un compte espèces isolé).
- **Modularisation du moteur analytique** : découpage de `portfolio_analytics.dart` (2 031 lignes) en **8 modules spécialisés** (`<= 385` lignes chacun).
- **Zéro fuite `TextEditingController`** : tous les contrôleurs de boîtes de dialogue sont désormais libérés dans des blocs `try / finally`.
- **Couleur exacte du widget Android en mode discret**, détection automatique de la locale système (`PlatformDispatcher`), câblage `AppLocalizations` sur les écrans principaux, et **Journal diagnostic local anonymisé** dans Paramètres (`AppLogger`).
- **Mode strict Dart & CI durcie** : activation de `strict-casts`, `strict-raw-types`, `unawaited_futures`, `use_build_context_synchronously`, version Flutter épinglée (`3.50.3`) et échec explicite en CI si le keystore de release manque sur un tag `v*`.

---

## v1.6.0 — Consolidation (Android SAF sans OAuth, Intégrité édition, Maths FX/Transferts, Sécurité & Perfs)

### Nouveauté majeure — Synchro sans OAuth
- **Support Android Storage Access Framework (SAF)** : ouvre et sauvegarde directement un `.portfolio` *in-place* via le sélecteur système Android (compatible **Syncthing, Nextcloud Files, Proton Drive, OneDrive, Google Drive local**) sans aucun token OAuth ni identifiant stocké.

### Intégrité des données & Édition
- **Préservation intégrale des métadonnées lors de l'édition** : modifier une opération conserve `source`, `preservedProtobufFields` et les unités `GROSS_VALUE` (taux FX exact du courtier).
- **Correction des doublons et corruptions d'édition** : déplacer une opération vers un autre compte/portefeuille ou changer de catégorie supprime proprement l'originale ; ajout de `FEES_REFUND`, `TAX_REFUND` et `INTEREST_CHARGE` dans l'éditeur + protection lecture seule sur les transferts appariés.
- **Téléchargement Google Drive atomique & sérialisé** via `replaceFileBytesAtomic` (mise à jour du format XML/Protobuf si modifié sur PC), suppression complète des backups `.bak` et mots de passe Keystore lors de la suppression d'un portefeuille, et fusion atomique du cache FX.

### Maths financières & UI
- **Filtre d'enveloppe corrigé sur les virements espèces (`TRANSFER_IN` / `TRANSFER_OUT`)** : conversion automatique en `deposit`/`removal` hors périmètre (zéro pic TTWROR artificiel).
- **Direction `TransactionUnit.exchangeRate` corrigée** (`amount / exchangeRate`) et appliquée de façon homogène dans toute l'analytique ; invalidation exacte du cache FX ; `totalGainRatio` basé sur le capital total investi (ne s'envole plus après vente partielle) ; garde-fou sur racine taxonomie à poids 0 et sur l'annualisation TTWROR < 30 jours.
- **Alertes de cours déclenchées automatiquement** après actualisation des cours, calcul exact des prochaines échéances DCA (`computeNextDcaDate`), libellé `Local` honnête sur l'Accueil, version dynamique lue via `PackageManager`, `GlobalCupertinoLocalizations` + synchronisation de la locale des formateurs.

### Sécurité, Réseau & CI/CD
- **WebDAV : `followRedirects = false`** (bloque les redirections 302 HTTP downgrade/SSRF), sanitisation du nom de fichier APK dans l'auto-updater, plafond 100 Mo sur Drive, décompression PDF bornée en $O(N)$, batching **CoinGecko** en 1 seul appel HTTP + `Security.upsertPricesBatch` en $O(P \log P)$ + fermeture propre des `http.Client`.
- **Hygiène Open Source** : séparation `ci.yml` / `release.yml`, extraction automatique des notes de version du `CHANGELOG.md`, ajout de `SECURITY.md` et `CONTRIBUTING.md`.

---

## v1.5.0 — Durcissement intégrité Protobuf, Maths FX/TTWROR, Biométrie fail-closed & Isolates

### Intégrité des données (Protobuf & Disque)
- **Round-trip Protobuf (`PPPBV1`) 100 % sans perte** :
  - Déduplication et encodage complet des transferts de titres (`portfolioTransfer` avec `otherPortfolio` et `otherUuid`).
  - Encodage et décodage exact de `TransactionUnit.exchangeRate` (`PDecimalValue` big-endian compatible `client.proto`).
  - Préservation binaire des champs Desktop inconnus sur **tous** les sous-objets (`Account`, `Portfolio`, `Transaction`, `Taxonomy`, `Classification`, `InvestmentPlan`, `Watchlist`).
  - Vérification stricte des bornes dans `_ProtoReader.skipField` (protection contre tout `RangeError` sur fichier corrompu).
- **Écriture disque sérialisée & sans race condition** : file d'écriture par portefeuille + fichiers temporaires `.tmp` à UUID unique + écriture unique (1 seul `.bak`) lors d'un DCA express.

### Exactitude financière & Visibilité
- **TTWROR exact avec dépôts ET retraits le même jour** : suivi séparé de `dayInflows` (début de journée) et `dayOutflows` (fin de journée), sans effacement silencieux des mouvements extrêmes.
- **Prise en compte des taux FX embarqués dans les transactions** (`TransactionUnit.forexAmount` / `exchangeRate`) + **bandeau d'avertissement visible** sur l'Accueil dès qu'un taux de change estimé (fallback hors-ligne) est utilisé.
- **Marqueurs `STOCK_SPLIT` affichés directement sur la courbe de chaque titre**.
- **Prévisionnel dividendes accéléré** de $O(D \times T)$ à $O(D \log T + T \log T)$ via timeline cumulée pré-indexée.

### Sécurité & Performances
- **Verrouillage biométrique strictement *fail-closed*** (ne déverrouille plus jamais silencieusement si la biométrie devient indisponible).
- **Widget Android déporté en `Isolate.run`** (supprime le double recalcul synchrone sur le thread UI).
- **Fermeture propre du thread natif `bgExecutor`** dans `MainActivity.onDestroy()`.

---

## v1.4.0 — Audit Correctifs Critiques (Licence 100 % Open Source, Maths TTWROR/Volatilité, Protobuf Lossless, Sécurité & Perfs ×250)

### Corrections critiques & Compatibilité Desktop
- **Licence 100 % Open Source (MIT / Apache-2.0)** : suppression définitive du package propriétaire `syncfusion_flutter_pdf`, remplacé par **Apache PDFBox-Android** (Apache-2.0) + extracteur PDF pur Dart en fallback (compatible F-Droid & redistribution MIT).
- **Round-trip Protobuf (`PPPBV1`) sans perte** : préservation binaire intégrale des champs desktop inconnus (dashboards, settings, attributs personnalisés…) et des événements `SecurityEvent` (`STOCK_SPLIT`).
- **XML 100 % conforme XStream Desktop** : suppression de la balise non standard `<exchangeRates>` dans `<client>` (les taux FX sont désormais stockés dans un cache local séparé `fx_rates_cache.json`).
- **Formule TTWROR corrigée les jours d'apports / DCA** : utilisation du dénominateur exact `prevWealth + inflow` (évite les pics aberrants lors des gros versements).
- **Volatilité annualisée, Sharpe & Sortino corrigés** : exclusion des week-ends à 0 % sur les marchés actions/ETF (et adaptation automatique à 365,25 j pour les portefeuilles actifs le week-end).
- **Cohérence comptable FIFO & Filtres** : tri déterministe achats avant ventes à horodatage égal, conversion de `transferIn`/`transferOut` dans le filtre d'enveloppe, soustraction de `feesRefund`/`taxRefund`, prise en compte des frais sur dividendes et taxes sur intérêts.

### Sécurité & Confidentialité
- **WebDAV durci contre SSRF & downgrade HTTP** : blocage strict de toute redirection vers `http://` ou un hôte/port différent avant envoi des identifiants.
- **Auto-updater GitHub « fail-closed » + SHA-256 en streaming** : l'installation est refusée si `SHA256SUMS.txt` manque ou est invalide, calcul du hash en O(1) RAM et lecture dynamique de la version installée via `PackageManager`.
- **Anti-Zip-Bomb borné en streaming** : décompression DEFLATE interrompue immédiatement à 100 Mo sans charger l'archive complète en RAM.
- **Permission Android 13+ `POST_NOTIFICATIONS`** vérifiée/demandée proprement avant notification, fermeture propre des sockets Google Drive (`_GoogleAuthClient.close()`), et workflow CI à privilèges minimaux (`contents: read` par défaut).

### Performances & Import PDF
- **Recherche binaire $O(\log P)$** sur les cours historiques (`Security.getPriceOn`) et les taux FX (×100 à ×250 plus rapide sur les portefeuilles multi-années).
- **Déport sur `Isolate.run`** du décodage/encodage XML/Protobuf et du chiffrement PBKDF2/AES-256 (zéro freeze UI).
- **Providers Riverpod optimisés via `.select(...)`** + injection propre de `SecureVaultService`.
- **Actualisation des cours en parallèle** (lots de 6), support `onlineId` pour CoinGecko et plage Yahoo Finance adaptative (`1mo` → `5y`).
- **Import PDF amélioré** : support multi-transactions par relevé, gestion de l'espace fine insécable (`\u202F`), signalement si la date n'est pas détectée, et séparation propre des couches `domain`/`features`.

---

## v1.3.0 — Méga mise à jour (Filtre enveloppes, PRU/Achats sur courbe, DCA 2 taps, FIRE, Sparkline Widget, 2 doigts & Snapshots)

### Nouveautés majeures
- **Filtre rapide par compte / enveloppe dès l'Accueil** (`Tous`, `PEA`, `CTO`, comptes espèces…) : filtre instantanément la courbe TTWROR, le TRI, les actifs et les statistiques sur une seule enveloppe.
- **Switcher multi-portefeuilles en 1 tap** depuis l'en-tête de l'Accueil + **recherche globale instantanée** (titres, ISIN, tickers, opérations).
- **Fiche détaillée par actif enrichie** : courbe du cours avec **ligne pointillée PRU (FIFO)**, **points d'achat (vert) et de vente (rouge)** tracés directement sur le graphe, filtres `3M / 6M / 1A / 3A / Max`, poids dans le portefeuille et **Yield on Cost (YoC)**.
- **Rééquilibrage « sans vendre » (spécial PEA / DCA)** dans **Taxonomies & Rééquilibrage** : saisis un montant d'apport (ex. 500 €) et l'app calcule la répartition optimale uniquement par achat pour te rapprocher de tes cibles sans rien vendre.
- **DCA Express en 2 taps** (icône éclair dans l'Accueil) : sélectionne un modèle DCA, ajuste si besoin le montant ou le cours actuel, et valide l'achat instantanément.
- **Simulateur d'intérêts composés & FIRE** (dans **Plus**) : pré-rempli avec ton vrai patrimoine et ton épargne mensuelle réelle, courbes 3 scénarios (Prudent / Médian / Optimiste) et année FIRE (règle des 4 %).
- **Calendrier des dividendes prévisionnels (12 prochains mois)** + **Yield on Cost (YoC)** par titre dans **Dividendes & Revenus**.
- **Comparaison à 2 doigts sur les graphiques** : pose 2 doigts sur la courbe TTWROR ou Patrimoine pour mesurer instantanément le gain en € et en % entre deux dates.
- **Auto-synchro Google Drive au lancement + bandeau de résolution de conflits** sur l'Accueil (sans jamais écraser une modification PC).
- **Snapshots locaux (5 dernières versions)** avec création manuelle et **restauration en 1 tap** dans **Paramètres**.
- **Mode discret intelligent** : démarrage discret en option + **secouer le téléphone** pour masquer/afficher les montants en € (les % restent toujours visibles).
- **Widget Android enrichi** : courbe **sparkline** native + variation **24h** + option **mode discret (% uniquement)**.
- **Import PDF courtiers FR enrichi** : détection et parsing dédiés pour **Fortuneo**, **Bourse Direct**, **Saxo Banque**, **Crédit Agricole**, en plus de BoursoBank, Trade Republic, Degiro, IBKR et Scalable Capital.

---

## v1.2.4 — Page de dons Crypto (BTC, ETH, XMR)

### Nouveautés
- **Page « Soutenir le projet »** accessible depuis **Plus → Soutenir le projet (Faire un don)** : adresses Bitcoin (BTC), Ethereum (ETH) et Monero (XMR) avec bouton copier en 1 clic et QR codes scannables.

---

## v1.2.3 — Navigation simplifiée à 4 onglets

### Améliorations
- **Suppression de l'onglet redondant « Patrimoine »** de la barre de navigation inférieure (désormais 4 onglets épurés : **Accueil**, **Perf.**, **Opérations**, **Plus**). La vue détaillée FIFO & Donut reste accessible depuis **Plus → État du patrimoine détaillé (FIFO)**.

---

## v1.2.2 — Renommage des fichiers `.portfolio`

### Nouveautés
- **Renommer un fichier `.portfolio`** directement depuis **Plus → Paramètres → Fichiers `.portfolio`** (icône crayon) : met à jour instantanément le nom dans l'app, le widget d'accueil et les exports.

---

## v1.2.1 — Correctif affichage mobile (onglets Performance & Dividendes)

### Corrections
- **Onglet Performance & Dividendes** : placement du sélecteur `TTWROR %` / `Valeur (€)` (et `Mois` / `Années`) en pleine largeur sous le titre pour éviter tout débordement hors de l'écran sur mobile.

---

## v1.2.0 — Nouvel onglet Accueil (TTWROR + Actifs à risque 24h/Total + Date précise)

### Nouveautés
- **Graphe TTWROR (%) en vedette** sur le 1er onglet Accueil (avec bascule optionnelle `TTWROR %` / `Valeur €`).
- **Date de début personnalisée** : nouveau bouton calendrier (`Date` / `Depuis le JJ/MM/AAAA`) permettant de choisir n'importe quelle date précise de départ du graphe TTWROR (synchronisé aussi avec l'onglet Performance).
- **Liste complète des actifs à risque (Risk-Based Assets)** directement sous le graphe, avec pour chaque titre :
  - **Gain sur les dernières 24h** (en € et en %)
  - **Gain total** (en € et en %)
  - **Nombre de pièces / parts** + cours unitaire
  - **Valeur totale** et poids dans le patrimoine + tri rapide (Valeur, 24h, Gain total, Nom).

---

## v1.1.4 — Mises à jour in-app depuis GitHub Releases (vérifiées SHA-256)

### Nouveautés
- **Bouton « Vérifier les mises à jour » & installation directe** dans **Plus → Paramètres → Mises à jour (GitHub)** :
  - Vérifie la dernière version sur GitHub Releases et affiche les notes de version.
  - Sélectionne automatiquement l'APK correspondant à l'architecture du téléphone (`arm64-v8a`, `armeabi-v7a`, `x86_64`, ou `universal`).
  - **Vérification cryptographique SHA-256 automatique** contre `SHA256SUMS.txt` avant de lancer l'installateur système Android (`FileProvider`).

---

## v1.1.3 — Correctif critique du graphique de patrimoine (changement d'heure DST)

### Corrections
- **Courbe d'évolution du patrimoine & TTWROR/TRI** : correction d'un bug lié au changement d'heure d'été (DST) où `DateTime.add(Duration(days: 1))` décalait la boucle journalière d'1 heure entre fin mars et fin octobre, ignorant les dépôts/achats d'été sur le graphique (remplacé par une arithmétique calendaire `DateTime(y, m, d + 1)` + clés entières `YYYYMMDD`).
- **Axe des dates du graphique** : suppression du chevauchement des deux dernières dates tout à droite (`11/26` / `12/26`).

---

## v1.1.2 — Correctif sélection des fichiers `.portfolio` sur Android

### Corrections
- **Import local `.portfolio` sur Android** : passage du sélecteur de fichiers en `FileType.any` (Android ne connaissant pas de type MIME pour `.portfolio`, le filtre par extension grisait les fichiers `.portfolio` et empêchait de cliquer dessus).
- **Taxonomies Protobuf (`PPPBV1`)** : distinction automatique entre comptes espèces (`account`) et titres (`security`) dans les affectations de taxonomies.

---

## v1.1.1 — Correctif majeur lecture des portefeuilles titres (PEA / CTO)

### Corrections
- **Lecture complète des portefeuilles d'investissement (PEA, CTO, Crypto)** sur les vrais fichiers Portfolio Performance Desktop :
  - Résolution des éléments `<portfolio reference="..."/>`, `<account reference="..."/>`, `<account-transaction reference="..."/>`, `<portfolio-transaction reference="..."/>` et `<latest reference="..."/>` lorsqu'XStream sérialise le portefeuille en imbriqué à l'intérieur d'un `<crossEntry class="buysell">` dans `<accounts>`.
  - Support natif du mode **XStream `ID_REFERENCES`** (`id="12"` ↔ `reference="12"`) et des références XPath absolues en plus des références XPath relatives.
  - Support des transferts de titres (`SECURITY_TRANSFER`) dans le décodeur binaire Protobuf `PPPBV1`.
- Ajout de tests automatisés sur les fichiers XML officiels de Portfolio Performance Desktop (`kommer.xml`, `client69.xml`, `client_with_id_references.xml`, `client_with_relative_references.xml`).

---

## v1.1.0 — Sécurité Niveau PC & Fonctions Avancées

### Sécurité & Durcissement (Parité & Au-delà de Portfolio Performance PC)
- **Chiffrement natif AES-256 compatible Portfolio Performance Desktop** (`PORTFOLIO\x01`, PBKDF2-HMAC-SHA1 65 536 itérations, AES-256-CBC/PKCS7) : ouvrez, modifiez et chiffrez vos fichiers `.portfolio` (XML & Protobuf) en toute transparence entre PC et Mobile.
- **Coffre matériel (Android Keystore / iOS Keychain)** via `flutter_secure_storage` pour stocker les mots de passe `.portfolio` et identifiants WebDAV.
- **Durcissement Android/iOS complet** :
  - `android:allowBackup="false"`, `android:fullBackupContent="false"` et `android:usesCleartextTraffic="false"` (HTTPS obligatoire).
  - **`FLAG_SECURE` activable** (bloque les captures d'écran et masque l'aperçu dans les apps récentes) + **voile de confidentialité** instantané sur `AppLifecycleState.inactive`.
  - **Verrouillage automatique par inactivité** configurable (`1 min`, `5 min`, `15 min`, `Jamais`) et mode **biométrie stricte** (sans repli code PIN).
  - **Protection anti-Zip-Bomb** à l'import (plafond 100 Mo / 50 entrées).
  - **Obfuscation Dart + minification R8** (`isMinifyEnabled = true`, `isShrinkResources = true`, `--obfuscate`) et script [generate_release_keystore.sh](scripts/generate_release_keystore.sh).

### Nouvelles fonctionnalités majeures
- **Support complet du format binaire Protobuf (`PPPBV1`)** de Portfolio Performance (lecture/écriture rapide, clair et chiffré AES-256).
- **Import de relevés PDF courtiers** : extraction automatique (BoursoBank, Trade Republic, Interactive Brokers, Degiro, Scalable Capital, générique) vers l'éditeur de transaction pré-rempli.
- **Superposition de Benchmarks & Alpha** dans l'écran Performance (Livret A 3 %, Inflation 2 %, ou n'importe quel titre/ETF du portefeuille).
- **Synchronisation WebDAV / Nextcloud / kDrive** (HTTPS strict + détection de conflits ETag `412`) en alternative sans Google.
- **Widget écran d'accueil Android natif** (`PortfolioPulseWidgetProvider`) affichant le patrimoine total et le TTWROR.
- **Alertes de cours locales & rappels DCA** (notifications Android 100 % locales sans serveur).
- **Écran Risques, Devises & Frais cumulés** : Ratios de **Sharpe** & **Sortino**, matrice de **corrélation entre actifs**, **exposition par devise** et cumul annuel des frais et impôts.

---

## v1.0.0 — Release initiale
- Moteur `.portfolio` XStream XML & ZIP, analytique financière complète (FIFO, TTWROR, TRI/IRR, Heatmap, Dividendes, Taxonomies & Rééquilibrage), CRUD complet, cours en direct Yahoo Finance / CoinGecko, Google Drive Sync et verrouillage par empreinte digitale.
