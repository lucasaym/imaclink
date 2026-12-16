// Historique des versions, affiché dans « À propos » (Host et Viewer).
// Rédigé en anglais et en français ; les autres langues affichent l'anglais.

import Foundation

struct ChangelogEntry {
    let version: String
    let date: String          // AAAA-MM-JJ
    let en: [String]
    let fr: [String]
}

enum Changelog {
    static let author = "Lucas Aymard"
    static let year = "2026"

    static func items(_ e: ChangelogEntry) -> [String] {
        L10n.shared.code == "fr" ? e.fr : e.en
    }

    static let entries: [ChangelogEntry] = [
        ChangelogEntry(version: "0.5.1", date: "2026-12-16", en: [
            "Quality no longer drops to BC1 when the iMac's display stalls for a second: the iMac keeps receiving and draws the latest picture as soon as it can.",
            "The Mac ignores such iMac-side stalls instead of mistaking them for a saturated cable.",
            "Panel fixes: tagline and changelog follow the language, aligned menus, open section scrolls into view, Arabic arrows.",
            "Snapshots stop at once if macOS denies screen recording, and log to their own file.",
        ], fr: [
            "La qualité ne retombe plus en BC1 quand l'affichage de l'iMac cale une seconde : l'iMac continue de recevoir et dessine la dernière image dès qu'il peut.",
            "Le Mac ne prend plus ces calages de l'iMac pour un câble saturé.",
            "Panneau : slogan et historique suivent la langue, menus alignés, la section ouverte remonte d'elle-même, flèches en arabe.",
            "Les captures s'arrêtent tout de suite si macOS refuse l'enregistrement de l'écran, et ont leur propre journal.",
        ]),
        ChangelogEntry(version: "0.5.0", date: "2026-12-16", en: [
            "18 languages with flags: the 10 most spoken plus the usual film and video game languages.",
            "Steadier panel: fixed size, scrolling sections, nothing spills out of its frame.",
            "About page with this changelog.",
            "Reworded tagline: the Mac shows the brain half, the iMac the body half.",
            "Built-in panel snapshots in every language (--snapshots) to check the layout.",
        ], fr: [
            "18 langues avec drapeaux : les 10 plus parlées et celles des films et des jeux vidéo.",
            "Panneau plus stable : taille fixe, sections qui défilent, plus rien ne sort de son cadre.",
            "Page À propos avec cet historique.",
            "Slogan retouché : le Mac met en valeur le cerveau, l'iMac le corps.",
            "Captures du panneau dans toutes les langues (--snapshots) pour vérifier l'affichage.",
        ]),
        ChangelogEntry(version: "0.4.0", date: "2026-12-15", en: [
            "Interface in 10 languages, English by default, Arabic right to left.",
            "New icon: a realistic 2015 iMac with a MacBook in front.",
            "Automatic quality no longer collapses after sleep.",
            "Test tools and report (tools/, TESTS.md).",
        ], fr: [
            "Interface en 10 langues, anglais par défaut, arabe de droite à gauche.",
            "Nouvelle icône : un iMac 2015 réaliste et un MacBook devant.",
            "La qualité automatique ne s'effondre plus après une veille.",
            "Outils et rapport de recette (tools/, TESTS.md).",
        ]),
        ChangelogEntry(version: "0.3.0", date: "2026-12-15", en: [
            "Menu bar panel instead of a plain menu.",
            "iMac settings and brightness controlled from the Mac.",
            "The iMac's keyboard and mouse can control the Mac.",
            "Wake-on-LAN for the iMac; best quality remembered per link.",
        ], fr: [
            "Panneau dans la barre de menus à la place d'un simple menu.",
            "Réglages et luminosité de l'iMac pilotés depuis le Mac.",
            "Le clavier et la souris de l'iMac peuvent piloter le Mac.",
            "Réveil de l'iMac par le réseau ; meilleure qualité mémorisée par lien.",
        ]),
        ChangelogEntry(version: "0.2.0", date: "2026-12-15", en: [
            "Adaptive quality: BC7, BC1 and HEVC.",
            "Mac sound on the iMac's speakers, no driver needed.",
            "Sleep, closed lid and reconnection after sleep.",
            "Viewer settings, diagnostics export.",
        ], fr: [
            "Qualité adaptative : BC7, BC1 et HEVC.",
            "Son du Mac sur les haut-parleurs de l'iMac, sans pilote.",
            "Veille, capot fermé et reconnexion après une veille.",
            "Réglages du Viewer, export des diagnostics.",
        ]),
        ChangelogEntry(version: "0.1.0", date: "2026-11-20", en: [
            "First version: the iMac becomes a wired display for the Mac.",
        ], fr: [
            "Première version : l'iMac devient un écran filaire pour le Mac.",
        ]),
    ]
}
