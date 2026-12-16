# Recette d'iMacLink 0.5.1

Recette du 16/12/2026. Les outils sont dans `tools/` et se relancent à chaque modification.

| # | Point testé | Comment | Résultat |
|---|---|---|---|
| 1 | Syntaxe Swift des 24 fichiers | analyseur tree-sitter-swift | ✓ |
| 2 | Traductions : 202 phrases × 17 langues, variables `%@` identiques, émoji 🧟 et repères du slogan `[ ]` `{ }` conservés | `python3 tools/check_i18n.py` | ✓ 202/202 partout |
| 3 | Aucune phrase d'interface oubliée en dur | extraction automatique de `L()`, `Lv()`, `status()`, `setWaiting()`, `LKey()` | ✓ |
| 4 | Arguments des traductions tous en texte (pas de nombre passé à `%@`) | revue des appels avec variables | ✓ |
| 5 | Protocole : 21 messages, chacun envoyé d'un côté et traité de l'autre | `python3 tools/check_protocol.py` | ✓ |
| 6 | Ordres Mac → iMac : 17 ordres envoyés = 17 traités (dont `language`) | idem | ✓ |
| 7 | État de l'iMac : 16 champs, tous remplis | idem | ✓ |
| 8 | Clavier/souris : 6 évènements, tailles écrites par l'iMac = tailles exigées par le Mac | idem | ✓ |
| 9 | `build.sh` : bash 3.2, bonnes pratiques | `bash -n`, `shellcheck` | ✓ aucune remarque |
| 10 | `build.sh host` puis `viewer` de bout en bout | exécuté avec des `swiftc`, `codesign`, `ditto`, `ssh`… simulés | ✓ apps complètes, Info.plist valides (0.5.0, région `en`), 17 fichiers de traduction + 18 `.lproj` dans chaque app, chaque demande d'autorisation traduite dans les 18 langues |
| 11 | Réglage automatique : veille du 15/12 rejouée | `python3 tools/test_logic.py` (portage à l'identique) | ✓ l'estimation reste à 900 Mbit/s (au lieu de 20) |
| 12 | Réglage automatique : saturation réelle, lien dégradé, palier mémorisé, palier forcé, démarrage | idem | ✓ |
| 12b | Calage de l'affichage de l'iMac (1 s, 2 s) : pas de descente ni de baisse de l'estimation ; iMac débordé en continu : descente quand même | `python3 tools/test_logic.py`, scénario G (rejoue la descente du 16/12 à 07:51) | ✓ |
| 13 | Paquet Wake-on-LAN (102 octets, adresses invalides refusées) | idem | ✓ |
| 14 | Icônes : `.icns` lisible en 16 → 1024 px, icône de barre de menus en modèle | Pillow | ✓ |
| 15 | Pied du panneau dans la langue la plus longue : globe (170 px) + ⓘ v0.5.0 + Quitter tiennent dans 352 px | calcul sur les traductions les plus longues (« Idioma del sistema », « বন্ধ করুন ») | ✓ |
| 16 | Auteur : « Lucas Aymard » seulement, aucun pseudo ni lien de dépôt dans les apps et la doc | recherche dans tout le projet | ✓ |
| 17 | Compilation Host (arm64, macOS 13) et Viewer (x86_64, macOS 12.3) | sur le MacBook, Command Line Tools, le 16/12 | ✓ 0 erreur, 0 avertissement |
| 18 | Mise en page dans les 18 langues, 7 pages (accueil, affichage, clavier/souris, énergie, iMac, avancé, à propos) | `--snapshots` : 126 captures, planches contact par page | 1re passe (thème sombre) : 6 défauts, corrigés ; 2e passe sur la 0.5.1 installée (thème clair) : ✓ rien ne déborde, slogan traduit partout, menus alignés, section ouverte visible, flèches arabes justes |
| 18b | Journaux du 15 et du 16/12 : cause des descentes en BC1 | 24 descentes relues : la plupart à ~1 020–1 080 ms ou ~2 030 ms d'aller-retour, signature de l'attente de 1 s de `nextDrawable()` sur l'iMac | ✓ cause trouvée, corrigée en 0.5.1 |
| 19 | Essais réels : panneau, langues, arabe de droite à gauche, clavier/souris de l'iMac, Wake-on-LAN, veille | sur les deux Mac | à faire |

## Changements de mise en page de la 0.5.0 (contre les « tressautements »)

- Panneau à taille fixe (380 × 640) : `NSPopover.contentSize` fixe, `sizingOptions` vides, aucune hauteur calculée à l'ouverture d'une section.
- Carte d'état à hauteur fixe (124 px), sections dans un `ScrollView`.
- Chiffres en largeur fixe (`monospacedDigit`) : le débit et la latence ne font plus bouger leur ligne.
- Libellés sur une ligne avec réduction automatique ; résumés de section tronqués ; menus déroulants à largeur fixe (140 px) ; choix segmentés sous leur titre.
- Paires de boutons côte à côte, ou l'une sous l'autre si la langue est trop longue (`ViewThatFits`).
- Message de confirmation en surimpression en bas, sans décaler le contenu.

## Défauts trouvés par les captures (1re passe, 16/12) et corrigés

1. **Slogan du pied de panneau resté en anglais** dans les 17 autres langues. La vue `TaglineText` n'avait aucun champ qui change avec la langue : SwiftUI la croyait identique et gardait l'ancien texte. Même défaut pour l'historique (`ChangelogBlock`). Correctif : champ `lang` dans les deux vues. Touchait aussi l'usage réel (changement de langue dans le panneau).
2. **5e ligne de la carte d'état réduite** (« Débit », « Durchsatz »…) : la carte de 124 px de haut était trop basse de quelques pixels. Hauteur minimale de 128 px au lieu d'une hauteur fixe.
3. **Menus déroulants mal alignés** dans la section iMac : le menu prend la largeur de son texte et se centrait dans sa colonne. Alignés à droite.
4. **Arabe** : flèche d'une section fermée vers la droite, d'une section ouverte vers le haut. Symboles explicites (gauche / bas) au lieu d'une rotation.
5. **Section ouverte en bas de liste** (Énergie, iMac) : son contenu restait caché sous le pied. La zone défile d'elle-même jusqu'à la section ouverte.
6. **Résumé « Control the M… » coupé** quand le titre de la section est long : un résumé court (« On » / « Aan » / « Activé »…) le remplace s'il ne tient pas.

## Défauts trouvés et corrigés pendant la recette

- 0.4 : textes des demandes d'autorisation restés en français dans l'Info.plist, messages d'erreur du son en français, résumé des diagnostics mixte, chute de l'estimation du débit après une veille (voir la recette 0.4).
- 0.5 : une clé en trop dans `ja.json` (retirée) ; le style du slogan de l'iMac sorti de la vue d'attente pour servir aussi aux réglages et à la page À propos ; l'outil de captures limité au fil principal (`@MainActor`) pour les compilateurs Swift récents.

## À vérifier sur les Mac (points 17 à 19)

0. **0.5.1** : utiliser le Mac une heure comme d'habitude ; `Host.log` ne doit plus montrer de « descente » avec un aller-retour de ~1 030 ms. Si `Viewer.log` contient « affichage bloqué par macOS », noter ce qui se passait à ce moment-là sur l'iMac.

1. Panneau : chaque section s'ouvre sans que le panneau change de taille ; rien ne déborde de sa carte.
2. Langue : passer en allemand (textes longs), en arabe (mise en page inversée), en japonais, puis revenir en anglais ; l'iMac suit.
3. ⓘ v0.5.0 en bas à droite : la page À propos s'ouvre, « Retour » ramène au panneau, l'historique s'affiche dans la langue choisie (français ou anglais).
4. Slogan : *your MacBook is the brain* en violet sur le Mac, *your iMac is the body* en violet sur l'iMac.
5. Clavier/souris de l'iMac, Wake-on-LAN, veille du Mac : comme en 0.4.
