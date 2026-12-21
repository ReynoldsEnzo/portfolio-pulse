# Portfolio Pulse — Compagnon Mobile pour Portfolio Performance

> [!WARNING]
> **Avertissement — Application « vibe codée » avec l'IA**
>
> Cette application a été **entièrement vibe codée à l'aide d'une IA**. Même si elle est conçue pour que tout reste local sur votre appareil (sans serveur tiers), **je ne garantis rien** concernant la sécurité, la confidentialité ou la fiabilité des calculs : on n'est jamais sûr à 100 % avec du code généré par IA.
>
> **Utilisez-la à vos propres risques**, gardez toujours une sauvegarde séparée de votre fichier `.portfolio` original, et n'hésitez pas à auditer le code source avant d'y charger des données sensibles.

Application mobile **Flutter (Android prioritaire ; UI compatible Linux / iOS sans intégrations natives Android)** open-source (100 % MIT / Apache-2.0) permettant de **lire, analyser et modifier** nativement les fichiers `.portfolio` (XML clair, ZIP, binaire Protobuf `PPPBV1` et chiffrés **AES-256**) du logiciel [Portfolio Performance](https://www.portfolio-performance.info/), avec synchronisation **Google Drive / WebDAV**, **verrouillage par empreinte digitale** et interface Fintech moderne.

## Fonctionnalités clés

- **Compatibilité `.portfolio` 100 % bidirectionnelle (XStream XML & ZIP)** : résolution/régénération exacte des références XPath relatives, échelles entières (`10²` / `10⁸`), `crossEntry`, `units` et préservation lossless des sections desktop (`dashboards`, `settings`, `properties`).
- **Sécurité & Confidentialité** :
  - **Verrouillage biométrique (empreinte digitale / Face ID / code appareil)** activable dans les paramètres à l'entrée de l'app et au retour en premier plan.
  - **Mode discret** en 1 tap pour masquer les montants.
  - **Backups automatiques `.bak`** (5 versions rotatives) avant chaque écriture.
- **Analytique financière complète (parité PC)** :
  - **Tableau de bord** : patrimoine total, graphique interactif patrimoine vs capital investi, périodes `1M` à `Max`.
  - **État du patrimoine** : positions détaillées, PRU FIFO, plus-values latentes & réalisées, répartition graphique, comptes multi-devises.
  - **Performance détaillée** : **TTWROR** cumulé & annualisé, **TRI / IRR**, volatilité annualisée, Max Drawdown, courbes comparatives et **Heatmap mensuelle**.
  - **Dividendes & Revenus** : graphiques mensuels/annuels, rendement sur coût, répartition par titre.
  - **Taxonomies & Rééquilibrage** : allocation réelle vs cible et montants exacts à acheter/vendre.
- **Édition complète & Cours en direct** :
  - CRUD complet pour les transactions (Achats, Ventes, Livraisons, Dividendes, Dépôts, Retraits, Intérêts, Frais, Taxes, Transferts).
  - Gestion des titres, comptes, portefeuilles, taxonomies, watchlists, plans d'épargne DCA et notes.
  - Mise à jour en direct des cours via **Yahoo Finance** & **CoinGecko** (+ taux FX et saisie manuelle).
- **Synchronisation Google Drive sécurisée** : cache hors-ligne, détection de conflits par MD5, import/export local et multi-portefeuilles.

## Installation de l'APK (Android)

Téléchargez `portfolio-pulse-universal.apk` (ou `portfolio-pulse-arm64-v8a.apk` pour la plupart des téléphones Android récents) depuis la section **Releases** de GitHub, puis installez-le sur votre téléphone Android.

## Développement & Build local

```bash
export PATH="$HOME/development/flutter/bin:$PATH"
export JAVA_HOME="$HOME/development/jdk-21"
export ANDROID_HOME="$HOME/Android/Sdk"

flutter pub get
flutter analyze
flutter test

# Compiler l'APK Android Release
flutter build apk --release

# Ou tester sur Linux Desktop
flutter run -d linux
```

## Publier une Release GitHub

Le workflow GitHub Actions [`.github/workflows/release.yml`](.github/workflows/release.yml) compile automatiquement les APKs et publie la **GitHub Release** dès qu'un tag `v*` est poussé :

```bash
git remote add origin https://github.com/<VOTRE_USER>/portfolio_performance_mobile.git
git push -u origin main
git push origin v1.0.0
```

> **Signature de production (optionnel)** : pour signer les releases CI avec votre propre keystore, ajoutez les secrets GitHub `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_PASSWORD` et `ANDROID_KEY_ALIAS`. Sans ces secrets, le workflow génère tout de même des APKs installables.

Voir [docs/GOOGLE_DRIVE_SETUP.md](docs/GOOGLE_DRIVE_SETUP.md) pour configurer gratuitement votre Client ID OAuth Google Drive.

## Soutenir le projet (Dons)

Si cette application open-source vous est utile :

- **Bitcoin (BTC)** : `bc1qtxk6pn6qwtlek0uzqqlud82hljua7g5kek3cax`
- **Ethereum (ETH)** : `0x1920Ed0CB04A810A042414299045296122af4d8F`
- **Monero (XMR)** : `85aufVs1qm9Lq9xnvJDByxYoNT7Kin9TN4xmE66A58aMPPfmeKD9cAxSECwnYnHgk25jGCnBrdEDYBjBcJxgnzrkMb29HSc`
