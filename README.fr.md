<p align="center"><img src="docs/AppIcon.png" width="160" alt="Icône iMacLink"></p>

# iMacLink

> 🧟 Façon Frankenstein : **ton MacBook est le cerveau**, **ton iMac est le corps**.

Utiliser un vieil iMac (5K ou autre) comme **écran externe filaire** d'un Mac récent, dans l'esprit d'apps comme RetinaRelay ou Luna Display. Le clavier et la souris de l'iMac peuvent aussi piloter le Mac : MacBook capot fermé, l'iMac devient un vrai poste de travail.

Par Lucas Aymard · version 0.5.1 · prototype sans garantie · interface en 18 langues, anglais par défaut.

🇬🇧 [English](README.md) · 🇫🇷 **Français** · 🇩🇪 [Deutsch](README.de.md) · 🇪🇸 [Español](README.es.md) · 🇮🇹 [Italiano](README.it.md) · 🇧🇷 [Português](README.pt-BR.md) · 🇯🇵 [日本語](README.ja.md) · 🇨🇳 [简体中文](README.zh-Hans.md)

## Fonctions

- **Écran étendu ou recopie** : un écran virtuel « iMac 5K » (2560×1440 @2x) sur le Mac, affiché en plein écran sur l'iMac. Position (gauche, droite, dessus, dessous) et nom de l'écran personnalisables.
- **Qualité qui s'adapte** : BC7 60 i/s → BC1 60 i/s → BC1 30 i/s → HEVC 60 i/s, choisi automatiquement selon ce que le lien supporte, ou forcé à la main. Seules les tuiles 64×64 modifiées partent.
- **Faible latence** : le GPU de l'iMac lit les blocs BC7/BC1 tels quels, sans rien décoder. Le curseur ne fait pas partie de l'image : sa position part à 250 Hz et l'iMac dessine le sien.
- **Son** du Mac sur les haut-parleurs de l'iMac, sans pilote à installer (capture Core Audio, macOS 14.2+), avec le volume du Mac relayé.
- **Clavier et souris de l'iMac → Mac** : pointeur, clics, défilement fluide du trackpad ou de la Magic Mouse, clavier et modificateurs.
- **Réglages de l'iMac depuis le Mac** : luminosité, veille, son, lancement à l'ouverture de session, réglages d'énergie recommandés… sans clavier sur l'iMac.
- **Énergie**, à la manière de caffeinate ou d'Amphetamine : garder le Mac éveillé, garder son écran allumé, mode capot fermé pour les MacBook (voir plus bas).
- **Reconnexion fiable** : après une veille, le Mac se reconnecte d'abord à la dernière adresse connue (environ 1 s), puis par Bonjour ; une connexion à moitié morte est repérée en 4 s ; l'iMac peut être réveillé par Ethernet (Wake-on-LAN).
- **Câble d'abord** : Thunderbolt Bridge ou Ethernet. Le Wi-Fi n'est jamais pris pour un câble et il est désactivé par défaut.
- **18 langues** : 🇬🇧 🇫🇷 🇩🇪 🇪🇸 🇮🇹 🇧🇷 🇳🇱 🇵🇱 🇹🇷 🇷🇺 🇸🇦 (de droite à gauche) 🇮🇳 🇧🇩 🇮🇩 🇯🇵 🇰🇷 🇨🇳 🇹🇼. L'iMac suit la langue du Mac.
- **Diagnostics** : statistiques en direct, journaux des deux côtés, export des diagnostics en un clic.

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

Toutes les secondes, le Mac regarde si le lien suit (images sautées, aller-retour). Il descend d'un palier quand ça coince et remonte quand le palier du dessus tient dans le débit mesuré, avec un temps de pause pour éviter le yo-yo. Un palier qui a tenu 30 s est mémorisé pour ce lien et repris à la connexion suivante.

## Installation

1. Télécharge **iMacLink-x.y.z.dmg** dans la [dernière version](https://github.com/lucasaym/imaclink/releases/latest) et ouvre-le.
2. Sur le Mac principal, glisse **iMacLink Host** dans Applications. Sur l'iMac, glisse **iMacLink Viewer** dans Applications.
3. Relie les deux Mac par un câble Thunderbolt ou Ethernet et ouvre les deux apps.

**Premier lancement.** Les apps ne sont pas encore notarisées par Apple : macOS bloque chacune une fois.
- macOS 15 Sequoia ou plus récent : ouvre l'app, clique sur *Terminé*, puis va dans *Réglages Système › Confidentialité et sécurité* et clique sur **Ouvrir quand même**.
- macOS 14 ou plus ancien (l'iMac par exemple) : clic droit sur l'app, *Ouvrir*, puis *Ouvrir* encore.

**Autorisations sur le Mac.** Autorise *l'enregistrement de l'écran* quand macOS le demande, puis relance iMacLink Host. Pour le son, macOS demande aussi d'enregistrer l'audio du système. Pour piloter le Mac avec le clavier et la souris de l'iMac : *Accessibilité*. Le panneau indique ce qui manque, avec un bouton vers le bon réglage.

| | Mac principal (iMacLink Host) | iMac (iMacLink Viewer) |
|---|---|---|
| Matériel | Mac Apple silicon | iMac Intel (développé et testé sur un 5K 2015, iMac17,1) |
| macOS | 13 Ventura ou plus récent (14.2+ pour le son) | 12.3 Monterey ou plus récent |

## Câblage

| Lien | Débit utile | Ce que ça donne |
|---|---|---|
| **Thunderbolt** (Thunderbolt Bridge) | ~8–10 Gbit/s | BC7 60 i/s en 5K natif. iMac 2015 = Thunderbolt 2 : adaptateur Apple Thunderbolt 3 (USB-C) → Thunderbolt 2 + câble Thunderbolt 2 |
| **Ethernet gigabit**, direct | 1 Gbit/s | BC7 sur le bureau, BC1 ou HEVC quand ça bouge beaucoup |
| Wi-Fi | variable | désactivé par défaut des deux côtés |

Avec un câble direct, macOS attribue des adresses 169.254.x.x et Bonjour trouve l'iMac tout seul. Si la découverte échoue :

```bash
open -a "iMacLink Host" --args --viewer 169.254.x.x
```

## Réglages conseillés sur l'iMac

1. Panneau du Mac › **iMac** (ou ⌘, dans le Viewer) → **Appliquer les réglages d'énergie recommandés…** (mot de passe à saisir sur l'iMac) et **Lancer le Viewer à l'ouverture de session**.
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

## Mode capot fermé (MacBook)

Branché sur secteur, un MacBook peut rester éveillé capot fermé grâce au mode « écran fermé » d'Apple. **Sur batterie, fermer le capot le met toujours en veille**, sauf avec `pmset disablesleep 1`, une commande réservée à l'administrateur.

*Énergie du Mac › Installer l'autorisation…* écrit une seule fois `/etc/sudoers.d/imaclink` (vérifié avec `visudo`), limité à ces deux commandes exactes :

```
<ton-utilisateur> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
```

Le mode capot fermé ne garde alors le Mac éveillé que pendant la diffusion. Il se coupe tout seul 2 minutes après la déconnexion de l'iMac, sous 20 % de batterie, en surchauffe critique et à la fermeture de l'app ; si l'app a planté, la veille normale est rétablie au lancement suivant. *Retirer l'autorisation…* supprime la règle. Pour tout remettre à la main : `sudo pmset -a disablesleep 0`.

## Diagnostics

- Journaux : `~/Library/Logs/iMacLink/Host.log` (Mac) et `Viewer.log` (iMac).
- Panneau du Host › Avancé › **Exporter les diagnostics…** : un zip sur le Bureau avec les deux journaux et un résumé (réglages de l'iMac et autorisations compris).
- Sur l'iMac, touche **i** (ou ⌃⌥⌘I) : statistiques à l'écran (palier, images/s, débit, temps de traitement, tampon audio).

## Développement

**Compiler depuis les sources** demande seulement les Command Line Tools (`xcode-select --install`), sans projet Xcode. Depuis le Mac principal, ceci compile les deux apps, installe le Host ici et le Viewer sur l'iMac par SSH :

```bash
bash build.sh all --install --deploy moi@mon-imac.local
```

| Commande | Effet |
|---|---|
| `bash build.sh host --install` | Host seul, installé et lancé sur ce Mac |
| `bash build.sh viewer --deploy moi@mon-imac.local` | Viewer seul, envoyé et installé sur l'iMac |
| `bash build.sh viewer --install` | Viewer compilé et installé sur la machine courante (tout iMac sous macOS 10.15+) |
| `bash build.sh` | détecte la machine : iMac → Viewer, sinon → Host |

Les apps compilées soi-même sont signées ad hoc : macOS redemande les autorisations après chaque recompilation.

**Les versions** sont fabriquées par GitHub : publier une version avec une étiquette `vX.Y.Z` égale à `VERSION` dans `build.sh` lance [`.github/workflows/release.yml`](.github/workflows/release.yml), qui compile les deux apps sur un Mac de GitHub, les met dans un `.dmg` avec `tools/make_dmg.sh` et l'attache à la version.

Avant chaque version :

```bash
python3 tools/check_i18n.py      # chaque langue a toutes les phrases, avec les mêmes variables
python3 tools/check_protocol.py  # chaque message envoyé d'un côté est traité de l'autre
python3 tools/test_logic.py      # scénarios du réglage automatique, paquet Wake-on-LAN
```

- **Captures du panneau dans toutes les langues** (macOS 14+) : `open -n -a "/Applications/iMacLink Host.app" --args --snapshots ~/Desktop/snapshots` produit 126 images (7 pages × 18 langues) avec un iMac fictif, puis l'app se ferme. Il faut l'autorisation d'enregistrement de l'écran.
- **Ajouter une langue** : copier `Resources/i18n/fr.json` vers `<code>.json` et traduire les valeurs (les clés sont les phrases anglaises), ajouter la langue et son drapeau à `L10n.languages` dans `Shared/L10n.swift`, créer `Resources/InfoPlist/<code>.lproj/InfoPlist.strings`, puis lancer `python3 tools/check_i18n.py`.
- **Icônes** : `Resources/AppIcon.icns` et les icônes de barre de menus sont générées par `docs/make_icon.py` et `docs/make_status_icon.py` (Python + cairocffi).
- Les commentaires du code et les journaux sont encore en français ; leur traduction est en cours.

Rapport de tests : [TESTS.md](TESTS.md) · historique des versions : [CHANGELOG.md](CHANGELOG.md) (en anglais).

## Limites

- Prototype non testé sur toutes les configurations. Si la compilation échoue ou si quelque chose se comporte bizarrement, ouvre une issue avec la sortie du Terminal ou le zip de diagnostics.
- L'écran virtuel passe par une API privée de CoreGraphics (`CGVirtualDisplay`), la même que DeskPad et BetterDisplay. Une mise à jour de macOS peut la casser.
- Son : macOS 14.2 minimum sur le Mac. Pas de micro dans l'autre sens.
- Clavier de l'iMac : ⌘Tab, Spotlight, Mission Control et les autres raccourcis système sont pris par l'iMac avant le Viewer. Les codes de touche sont physiques : garde la même disposition de clavier des deux côtés.
- Réveil par le réseau : seulement par Ethernet, avec `womp 1` sur l'iMac (compris dans les réglages recommandés). Le MacBook, lui, ne se réveille pas depuis l'iMac.
- En recopie, si les formats d'écran diffèrent, l'image est étirée.

## Licence

MIT, voir [LICENSE](LICENSE). © 2026 Lucas Aymard.
