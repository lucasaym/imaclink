<p align="center"><img src="docs/AppIcon.png" width="160" alt="Icône iMacLink"></p>

# iMacLink

> 🧟 Frankenstein-style: **your MacBook is the brain**, **your iMac is the body**.

Utiliser un vieil iMac (5K ou autre) comme **écran externe filaire** d'un Mac récent, dans l'esprit d'apps comme RetinaRelay ou Luna Display. Le clavier et la souris de l'iMac peuvent aussi piloter le Mac : MacBook capot fermé, l'iMac devient un vrai poste de travail.

Auteur : Lucas Aymard. Version 0.5.1, prototype sans garantie. Interface en 18 langues, anglais par défaut.

## Le principe

```
 Mac principal (Host)                                     iMac (Viewer)
 ───────────────────                                      ─────────────
 Écran virtuel « iMac 5K » 2560×1440 @2x                  Fenêtre plein écran
        │ ScreenCaptureKit (BGRA 5120×2880)                      ▲
        ▼                                                        │ Metal : BC7/BC1 lus tels quels
 Palier choisi automatiquement :                                 │ par le GPU, HEVC décodé en matériel
   BC7 60 i/s → BC1 60 i/s → BC1 30 i/s → HEVC 60 i/s            │
        │ diff par tuiles 64×64 + LZ4 (BC)                       │
        ▼                                                        │
 TCP sur Thunderbolt Bridge / Ethernet ─────────────────────────►┘
 Canal de contrôle séparé : curseur 250 Hz, ping 60 Hz, son, volume, veille de l'écran,
 réglages de l'iMac pilotés depuis le Mac, clavier et souris de l'iMac → Mac
```

- **BC7/BC1 plutôt qu'un codec vidéo** : l'iMac n'a rien à décoder, son GPU lit les blocs directement. Seules les tuiles modifiées partent.
- **Réglage automatique** : toutes les secondes, iMacLink regarde si le lien suit (images sautées, aller-retour). Il descend d'un palier quand ça coince, et remonte quand le palier du dessus tient dans le débit mesuré. Après une descente, la remontée est bloquée un moment pour éviter le yo-yo.
- **Le Wi-Fi n'est jamais pris pour du filaire** : le type de lien est lu sur le chemin réel de la connexion.
- **Le curseur ne fait pas partie de l'image** : sa position part à 250 Hz sur le canal de contrôle et l'iMac déplace son propre curseur.

## Nouveautés de la 0.5.1

- **La qualité ne retombe plus en BC1 pour rien.** Les journaux du 15 et du 16/12 montraient des descentes en BC1 avec un aller-retour d'environ 1 030 ms. Ce n'était pas le câble : sur l'iMac, macOS faisait parfois attendre le Viewer jusqu'à 1 s avant de lui donner une surface où dessiner, et toute la réception se figeait pendant ce temps. Désormais l'iMac continue de recevoir, garde l'image à jour et la dessine dès qu'une surface se libère. Ces blocages sont notés dans `Viewer.log` (« affichage bloqué par macOS »).
- **Le Mac reconnaît ces calages** (temps passé sur l'iMac ≥ 700 ms) et ne baisse plus la qualité pour eux, même avec un Viewer plus ancien. Si l'iMac est vraiment débordé trois secondes de suite, le réglage normal reprend.
- Corrections du panneau trouvées grâce aux captures : slogan et historique qui restaient en anglais, menus alignés, section ouverte qui remonte d'elle-même, flèches en arabe, résumé court si le titre est long.
- Les captures s'arrêtent tout de suite si macOS refuse l'enregistrement de l'écran (au lieu de 126 échecs) et écrivent dans leur propre journal, `Host-snapshots.log`.

## Nouveautés de la 0.5.0

- **18 langues, avec leur drapeau** : celles qu'on trouve par défaut dans les jeux et les films, plus le top 10 mondial. Dans l'ordre du menu : 🇬🇧 English (par défaut), 🇫🇷 Français, 🇩🇪 Deutsch, 🇪🇸 Español, 🇮🇹 Italiano, 🇧🇷 Português (Brasil), 🇳🇱 Nederlands, 🇵🇱 Polski, 🇹🇷 Türkçe, 🇷🇺 Русский, 🇸🇦 العربية, 🇮🇳 हिन्दी, 🇧🇩 বাংলা, 🇮🇩 Bahasa Indonesia, 🇯🇵 日本語, 🇰🇷 한국어, 🇨🇳 简体中文, 🇹🇼 繁體中文. « Langue du système » reconnaît aussi le chinois de Hong Kong et de Taïwan (traditionnel).
- **Panneau du Mac stable** : taille fixe (380 × 640), il ne change plus de hauteur quand une section s'ouvre ou qu'un chiffre bouge. Les sections défilent à l'intérieur. Les textes longs (allemand, néerlandais…) se réduisent ou passent à la ligne au lieu de sortir de leur cadre. Les chiffres qui changent gardent une largeur fixe. Le message de confirmation s'affiche en surimpression au lieu de pousser le contenu.
- **Page « À propos »** : bouton ⓘ à côté du numéro de version, en bas à droite du panneau. Version, auteur, slogan, versions du Mac et de l'iMac, protocole, langues et **historique des versions**. Côté iMac : menu *iMacLink Viewer › À propos* et bouton dans les réglages.
- **Slogan reformulé** : « 🧟 Frankenstein-style: your MacBook is the brain, your iMac is the body. » Le Mac met en avant *your MacBook is the brain*, l'iMac met en avant *your iMac is the body* : on voit tout de suite quel côté fait quoi.
- **Captures automatiques du panneau** (pour vérifier la mise en page dans toutes les langues) : `open -n -a "/Applications/iMacLink Host.app" --args --snapshots ~/Downloads/iMacLink-0.5.1/snapshots` produit 126 images (7 pages × 18 langues) avec un iMac fictif, puis l'app se ferme. Demande l'autorisation d'enregistrement de l'écran.

Le protocole ne change pas (version 3) : un Viewer 0.4 reste compatible, mais redéploie les deux apps pour avoir la page À propos et le slogan côté iMac.

## Nouveautés de la 0.4.0

- **10 langues** (18 depuis la 0.5.0) : les 10 langues les plus parlées au monde (classement Ethnologue 2025) — anglais (par défaut), chinois simplifié, hindi, espagnol, arabe (mise en page de droite à gauche), français, bengali, portugais, russe, indonésien. Choix dans le panneau du Mac (globe, en bas), ou « langue du système ». L'iMac suit la langue du Mac, sauf s'il a la sienne dans ses réglages. Les demandes d'autorisation de macOS sont traduites aussi.
- **Logo retravaillé** : iMac 2015 de face (cadre alu, vitre noire, caméra, menton, pied coudé), MacBook avec son encoche au premier plan.
- **Slogan** 🧟 discret en bas du panneau du Mac, sous le titre de l'écran d'attente de l'iMac et dans ses réglages.
- **Réglage automatique de la qualité** : une seconde lente isolée ne fait plus chuter l'estimation du débit ; un lien vraiment dégradé la fait baisser de 20 % par seconde.
- **Outils de recette** dans `tools/` (voir [TESTS.md](TESTS.md)).

Ajouter une langue : copier `Resources/i18n/fr.json` vers `<code>.json`, traduire les valeurs, ajouter la langue et son drapeau à `L10n.languages` (`Shared/L10n.swift`), créer `Resources/InfoPlist/<code>.lproj/InfoPlist.strings`, puis `python3 tools/check_i18n.py`.

## Nouveautés de la 0.3.0

**Interface**
- Icône violette pour les deux apps et icône dédiée dans la barre de menus (atténuée tant que l'iMac n'est pas connecté).
- Le menu du Host devient un **panneau** : état en direct (lien, palier, latence, ping, débit), sections repliables (Affichage, Son, Clavier et souris, Énergie, iMac, Avancé), interrupteurs avec une ligne d'explication. Clic droit sur l'icône : démarrer/arrêter, réveiller l'iMac, quitter.
- Écran d'attente de l'iMac refait : logo, dégradé violet, état de la connexion, câble détecté.

**Fonctions ajoutées**
- **Réglages de l'iMac depuis le Mac** (section iMac du panneau) : plus besoin d'un clavier sur l'iMac pour atteindre ⌘,. Luminosité de l'écran de l'iMac, éveil, extinction, son, câble seul, lancement automatique, réglages d'énergie recommandés, extinction immédiate de l'écran, relance du Viewer.
- **Clavier et souris de l'iMac → Mac** (autorisation Accessibilité) : souris, clics, défilement fluide du trackpad ou de la Magic Mouse, clavier et modificateurs. Une touche réveille l'écran du Mac. Sur l'iMac, ⌃⌥⌘Q, ⌃⌥⌘, et ⌃⌥⌘I restent pour le Viewer.
- **Réveil de l'iMac par le réseau** (Wake-on-LAN) : l'iMac donne ses adresses MAC à la connexion ; s'il ne répond plus pendant 5 s, le Mac envoie le paquet magique sur ses interfaces filaires. Aussi en bouton.
- **Palier mémorisé par lien** : le palier qui a tenu 30 s est repris directement à la reconnexion suivante.
- Correctif : après une veille, l'estimation du débit tombait à 20–50 Mbit/s (la première image 5K, lente, était prise pour un lien saturé). Les 3 premières secondes ne comptent plus, et une seconde « lente » où presque rien n'est parti ne touche plus l'estimation.
- Son activé ou coupé sur l'iMac en cours de session : pris en compte sans reconnexion.

Le protocole passe en version 3 : **redéploie les deux apps ensemble** (commande ci-dessous).

## Nouveautés de la 0.2.0

**Affichage, son et diagnostics**
- Échelle de qualité BC7 / BC1 / HEVC avec réglage automatique, ou palier forcé (menu Qualité).
- Son du Mac sur les haut-parleurs de l'iMac, sans pilote à installer (capture Core Audio, macOS 14.2+), et volume du Mac relayé.
- Position de l'iMac (gauche, droite, dessus, dessous) et **nom de l'écran** personnalisable.
- Ping 60 Hz, latence et débit dans le menu, journaux des deux côtés, **Exporter les diagnostics…** (zip avec le journal du Mac et celui de l'iMac).
- La veille de l'écran du Mac éteint l'iMac, son réveil le rallume.

**Énergie (à la manière de caffeinate ou d'Amphetamine)**
- Empêcher la veille du Mac : jamais / pendant la diffusion / toujours tant que l'app tourne.
- Garder l'écran du Mac allumé.
- **Mode capot fermé (MacBook)** : le Mac reste éveillé capot fermé pendant la diffusion. Garde-fous : coupé 2 minutes après la déconnexion de l'iMac, sous 20 % de batterie, en surchauffe, à la fermeture de l'app, et rétabli au lancement suivant si l'app a planté.
- Lancer à l'ouverture de session.

**Reconnexions (le problème après une veille)**
- Pendant la veille de l'écran, la connexion **reste ouverte** : seul l'écran de l'iMac s'éteint.
- Au réveil de l'écran, la capture est reconstruite (ScreenCaptureKit s'arrête souvent après une veille).
- Avant une veille du système, le Mac prévient l'iMac. Au réveil, il se reconnecte d'abord à la **dernière adresse connue** (pas d'attente Bonjour), puis par Bonjour.
- Une connexion à moitié morte est détectée en 4 s des deux côtés (ping 60 Hz) et relancée.
- L'iMac accepte une nouvelle session même si l'ancienne n'est pas fermée proprement.
- L'écran virtuel est gardé 30 s après une coupure : les fenêtres ne sautent pas sur l'écran du Mac.

**Réglages du Viewer (⌘, sur l'iMac)**
- Garder l'iMac éveillé : toujours / seulement connecté / jamais (l'équivalent de caffeinate).
- Éteindre l'écran de l'iMac avec celui du Mac, ou après N minutes sans connexion.
- Bouton « réglages d'énergie recommandés » : `pmset -a sleep 0 womp 1 autorestart 1 powernap 0`.
- Câble uniquement (refuser le Wi-Fi), délai de détection d'une coupure.
- Lancement à l'ouverture de session **avec relance automatique après un plantage** (LaunchAgent).
- Son : activé ou non, tampon audio.

## Installation

Il faut seulement les Command Line Tools (`xcode-select --install`), pas Xcode.

**Le plus simple, depuis le MacBook** (compile les deux, installe le Host ici et le Viewer sur l'iMac par SSH) :

```bash
cd ~/Downloads/iMacLink-0.5.1
bash build.sh all --install --deploy moi@mon-imac.local
```

Le Viewer est compilé sur le MacBook pour Intel (`x86_64`, macOS 12.3+), copié sur l'iMac, installé dans `/Applications` et relancé. Pas besoin d'outils de développement sur l'iMac. Pour un iMac plus ancien que macOS 12.3, compile le Viewer sur l'iMac lui-même (`bash build.sh viewer --install`, macOS 10.15+).

Autres commandes :

| Commande | Effet |
|---|---|
| `bash build.sh host --install` | Host seul, installé et lancé sur ce Mac |
| `bash build.sh viewer --deploy moi@mon-imac.local` | Viewer seul, envoyé et installé sur l'iMac |
| `bash build.sh viewer --install` | Viewer installé sur la machine courante |
| `bash build.sh` | détecte la machine : iMac → Viewer, sinon → Host |

**Au premier lancement du Host** : autorise-le dans *Réglages Système › Confidentialité et sécurité › Enregistrement de l'écran*, puis relance-le. Pour le son, macOS demande aussi l'autorisation d'enregistrer l'audio du système. Pour le clavier et la souris de l'iMac : *Accessibilité*. La signature étant ad hoc, c'est à refaire après chaque recompilation (le panneau signale ce qui manque, avec un bouton vers le bon réglage).

## Câblage

| Lien | Débit | Ce que ça donne |
|---|---|---|
| **Thunderbolt** (Thunderbolt Bridge) | ~8–10 Gbit/s utiles | BC7 60 i/s en 5K natif. iMac 2015 = Thunderbolt 2 : adaptateur Apple Thunderbolt 3 (USB-C) → Thunderbolt 2 + câble Thunderbolt 2 |
| **Ethernet gigabit** direct | 1 Gbit/s | BC7 sur le bureau, BC1 ou HEVC quand ça bouge beaucoup |
| Wi-Fi | variable | désactivé par défaut des deux côtés |

Avec un câble direct, macOS attribue des adresses 169.254.x.x et Bonjour trouve l'iMac tout seul. Si la découverte échoue :

```bash
open -a "iMacLink Host" --args --viewer 169.254.x.x
```

## Réglages conseillés sur l'iMac

1. Panneau du Mac › **iMac** (ou ⌘, dans le Viewer) → **Appliquer les réglages recommandés** (mot de passe à saisir sur l'iMac) et **Lancer le Viewer à l'ouverture de session**.
2. *Préférences Système › Utilisateurs et groupes › Options* → **connexion automatique** (impossible si FileVault est activé).
3. *Préférences Système › Sécurité et confidentialité › Général* → décocher **Exiger le mot de passe** après la suspension d'activité ou l'économiseur d'écran. Sinon, au réveil, l'écran de verrouillage de l'iMac cache l'image du Mac.

Les réglages du Viewer se changent depuis le panneau du Mac, ou en SSH :

```bash
ssh moi@mon-imac.local defaults write com.lucasaymard.imaclink.viewer keepAwake -int 2
```

| Clé | Valeurs (défaut en gras) |
|---|---|
| `keepAwake` | 0 jamais, 1 pendant la connexion, **2 toujours** |
| `sleepDisplayWithHost` | **true** / false |
| `blankAfterMinutes` | 1, **5**, 15, 0 = jamais |
| `wiredOnly` | **true** / false |
| `timeoutSeconds` | 2, **4**, 8 |
| `audioEnabled` / `audioBufferMs` | **true** / **60** |

## Mode capot fermé : ce qu'il installe

macOS ne laisse un MacBook éveillé capot fermé qu'avec `pmset disablesleep 1`, une commande réservée à l'administrateur. *Énergie › Installer l'autorisation…* écrit une seule fois `/etc/sudoers.d/imaclink` (vérifié avec `visudo`), limité à ces deux commandes exactes :

```
lucas ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

*Retirer l'autorisation…* le supprime. Pour tout remettre à la main : `sudo pmset -a disablesleep 0`.

## Diagnostics

- Journaux : `~/Library/Logs/iMacLink/Host.log` (Mac) et `Viewer.log` (iMac).
- Panneau du Host › Avancé › **Exporter les diagnostics…** : zip sur le Bureau avec les deux journaux et un résumé (réglages de l'iMac et autorisations compris).
- Sur l'iMac, touche **i** (ou ⌃⌥⌘I) : statistiques à l'écran (palier, images/s, débit, temps de traitement, tampon audio).

## Icônes

`Resources/AppIcon.icns` et les icônes de barre de menus sont générées par `docs/make_icon.py` et `docs/make_status_icon.py` (Python + cairocffi), donc modifiables.

## Limites

- Prototype non testé sur toutes les configurations : en cas d'erreur de compilation ou de comportement étrange, envoie la sortie du Terminal ou le zip de diagnostics.
- L'écran virtuel passe par une API privée de CoreGraphics (`CGVirtualDisplay`), la même que DeskPad et BetterDisplay. Une mise à jour de macOS peut la casser.
- Son : macOS 14.2 minimum sur le Mac. Pas de micro dans l'autre sens.
- Pas de zstd (LZ4 seulement) ni de pause AirDrop/Handoff pour le Wi-Fi : inutiles en filaire.
- Clavier de l'iMac : ⌘Tab, Spotlight, Mission Control et les autres raccourcis système sont pris par l'iMac avant le Viewer. Les codes de touche sont physiques : garde la même disposition (AZERTY) des deux côtés.
- Réveil par le réseau : seulement par Ethernet, avec `womp 1` sur l'iMac (réglages recommandés). Le MacBook, lui, ne se réveille pas depuis l'iMac.
- En recopie, si les formats d'écran diffèrent, l'image est étirée.

## Licence

MIT, voir [LICENSE](LICENSE). © 2026 Lucas Aymard.
