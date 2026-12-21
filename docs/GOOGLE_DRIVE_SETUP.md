# Configuration de la synchronisation Google Drive

Portfolio Pulse utilise l'API **Google Drive v3** directement depuis votre téléphone (aucun serveur tiers — vos fichiers `.portfolio` restent strictement entre votre appareil et votre Google Drive).

## Étapes gratuites sur Google Cloud Console (5 minutes)

1. Rendez-vous sur [Google Cloud Console](https://console.cloud.google.com/) et créez un projet (ex. `Portfolio Pulse`).
2. Dans **API et services → Bibliothèque**, activez **Google Drive API**.
3. Dans **API et services → Écran de consentement OAuth** :
   - Choisissez **Externe**, renseignez le nom de l'application et votre email.
   - Ajoutez le champ d'application (scope) : `https://www.googleapis.com/auth/drive`.
   - Dans **Utilisateurs tests**, ajoutez votre propre adresse Gmail (indispensable en mode test, entièrement gratuit).
4. Dans **API et services → Identifiants → Créer des identifiants → ID client OAuth** :
   - **Pour Android** :
     - Type : **Android**
     - Nom du package : `com.portfoliopulse.portfolio_pulse`
     - Empreinte SHA-1 de votre clé de signature (debug ou release) :
       ```bash
       keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android -keypass android
       ```
   - **Pour iOS** :
     - Type : **iOS**
     - ID du bundle : `com.portfoliopulse.portfolioPulse`
     - Téléchargez le fichier plist et ajoutez `CFBundleURLTypes` avec le `REVERSED_CLIENT_ID` dans `ios/Runner/Info.plist`.

## Fonctionnement de la synchronisation PC ↔ Mobile

1. Sur votre PC, placez votre fichier `.portfolio` dans un dossier synchronisé avec Google Drive (Google Drive pour ordinateur).
2. Sur votre téléphone, ouvrez **Plus → Synchronisation Google Drive → Se connecter → Ouvrir depuis Drive** et choisissez votre fichier `.portfolio`.
3. À chaque modification sur téléphone :
   - Une sauvegarde locale `.bak` (5 versions rotatives) est créée automatiquement avant l'écriture.
   - Cliquez sur **Synchroniser** pour envoyer vos modifications sur Drive.
   - Si le fichier a été modifié entre-temps sur votre PC, l'application détecte le conflit via l'empreinte **MD5** et vous propose de **Garder la version mobile**, **Garder la version PC**, ou **Enregistrer en copie séparée**.
