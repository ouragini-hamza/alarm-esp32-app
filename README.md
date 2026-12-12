# Alarme ESP32

Application Flutter Android de pilotage d’une alarme ESP32 + SIM800L par SMS, destinée à un usage avec Tunisie Telecom.

## Compilation

Installez Flutter stable (3.50 ou ultérieur), Java 17, Android SDK et Gradle 9.3.1, puis lancez depuis la racine :

```shell
flutter pub get
dart run flutter_launcher_icons -f flutter_launcher_icons_android.yaml
flutter test
flutter build apk --release
```

`pubspec.yaml` configure également la même image source pour iOS. Ce dépôt ne contient actuellement que le projet Android; le workflow utilise donc une configuration Android seule. Une fois le projet iOS ajouté, lancez `dart run flutter_launcher_icons` pour générer les icônes des deux plateformes.

Le fichier compilé est `build/app/outputs/flutter-apk/app-release.apk`. Les versions CI utilisent la clé de développement Android pour les tests; elles ne sont pas signées avec une clé de production et ne doivent pas être publiées sur un store sans configuration de signature dédiée.

## Téléchargement

Après la première exécution réussie du workflow GitHub Actions sur `main`, l’APK de la dernière release est accessible à l’URL stable :

<https://github.com/ouragini-hamza/alarm-esp32-app/releases/latest/download/app-release.apk>

Le workflow s’exécute sur chaque push vers `main`, teste le protocole SMS, construit l’APK et publie une release `latest` avec un tag unique. Il utilise uniquement la permission GitHub `contents: write`; aucune clé de signature secrète n’est requise.

## Installation Android (sideload)

1. Téléchargez `app-release.apk` sur le téléphone Android.
2. Autorisez temporairement l’installation depuis cette source dans **Paramètres > Applications > Accès spécial > Installer des applications inconnues**.
3. Ouvrez l’APK et confirmez l’installation. Le build CI de test est signé avec une clé de développement, pas une clé de production.
4. Au premier lancement, configurez le mot de passe, le numéro tunisien `+216XXXXXXXX`, la SIM sortante et les permissions SMS/téléphone.

Android demandera les permissions nécessaires pour envoyer/recevoir les SMS et consulter les abonnements SIM. Sur un téléphone double SIM, choisissez SIM 1 ou SIM 2 en vérifiant le nom de l’opérateur affiché; le choix est conservé sur l’appareil. Les deux transports disponibles (adaptateur local compatible `flutter_sms_plus` et canal Kotlin natif) utilisent l’identifiant d’abonnement réellement sélectionné. Une SIM absente, inactive ou non autorisée provoque une erreur visible et aucun envoi de secours vers une autre SIM.

Les SMS entrants provenant uniquement du numéro ESP32 configuré sont conservés dans l’historique local; les alertes de démarrage et de solde critique produisent une notification Android lorsque les permissions sont accordées. Les essais automatisés ne contactent aucun numéro et n’exigent pas de téléphone connecté.

## Commandes SMS prises en charge

Sortantes : `ETAT`, `ACTIVER`, `DESACTIVER`, `SOLDE`, `R:<CODE>` (8 à 20 chiffres) et `HELP`. Les réponses d’état, solde, recharge ainsi que les alertes de démarrage et de solde critique sont interprétées dans l’application.

Le mot de passe local est stocké sous forme de hash SHA-256 salé dans `flutter_secure_storage`. L’app se verrouille après cinq minutes d’inactivité par défaut; l’intervalle, la biométrie et les préférences d’affichage/notifications se configurent dans les paramètres.
