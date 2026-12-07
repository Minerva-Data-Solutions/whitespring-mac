// Every text the person sees, in Catalan, in one place (a second language would start here).
import Foundation

enum L {
  static let appName = "Whitespring"
  // Menu
  static let running = "En marxa"
  static let stop = "Atura"
  static let switchTask = "Canvia de tasca"
  static let startSuggested = "Comença la suggerida"
  static let startOther = "Comença una tasca"
  static let noTimer = "Cap temporitzador en marxa"
  static let nothingSuggested = "No hi ha cap tasca suggerida"
  static let quickAdd = "Apunta a la llista…"
  static let openWeb = "Obre Whitespring"
  static let settings = "Configuració…"
  static let settingsTitle = "Whitespring · Configuració"
  static let menuBarHint = "Whitespring viu a la barra de menús, a dalt a la dreta. Si no hi veus la icona, la barra és plena i macOS l'amaga rere la càmera: treu-ne alguna altra arrossegant-la amb ⌘ fora de la barra, o amaga-la a Configuració del Sistema → Barra de menús."
  static let quit = "Surt"
  static let offline = "Sense connexió"
  static let offlineHelp = "Les accions tornaran quan hi hagi xarxa."
  static let signedOut = "Entra a la teva instal·lació…"
  static let refresh = "Actualitza"
  // Quick capture
  static let quickTitle = "Apunta a la llista ràpida"
  static let quickPlaceholder = "Què has de fer?"
  static let quickAdded = "Afegit a la teva llista"
  static let quickHint = "Retorn per afegir · Esc per tancar"
  // Settings
  static let address = "Adreça de la instal·lació"
  static let addressHelp = "La que obres al navegador, per exemple whitespring.example.com."
  static let signIn = "Entra"
  static let signingIn = "S'està obrint l'inici de sessió…"
  static let signOut = "Tanca la sessió"
  static let signedInAs = "Has entrat com a"
  static let tokenTitle = "Aquesta instal·lació no té l'inici de sessió per a apps"
  static let tokenHelp = "Crea un token personal a Configuració → Accés per API (lectura i escriptura) i enganxa'l aquí."
  static let tokenField = "Token personal (ws_…)"
  static let tokenSave = "Desa el token"
  static let openApiSettings = "Obre Accés per API"
  static let shortcut = "Drecera per apuntar"
  static let launchAtLogin = "Obre en iniciar el Mac"
  static let launchNeedsApproval = "Cal permetre-ho a Configuració del Sistema → General → Ítems d'inici."
  static let badAddress = "Aquesta adreça no és vàlida. Ha de ser https://…"
  static let denied = "No s'ha donat accés."
  static let expired = "La sessió ha caducat o s'ha revocat. Torna a entrar."
  static let unreachable = "No s'ha pogut connectar amb la instal·lació."
  static let keychainKept = "S'ha tancat la sessió, però el Clauer no l'ha deixat esborrar. Esborra «app.whitespring.desktop» a l'app Accés a Clauers."
  static func shortcutTaken(_ label: String) -> String { "Una altra app ja fa servir \(label). Tria'n una altra." }
  static func failed(_ code: String) -> String { "No s'ha pogut fer (\(code))." }
  static func errorText(_ code: String) -> String {
    switch code {
    case "timer_running": "Ja hi ha un temporitzador en marxa."
    case "period_locked": "Aquest mes ja està tancat."
    case "forbidden", "not_found": "No tens accés a aquesta tasca."
    case "rate_limited": "Massa peticions; torna-ho a provar d'aquí a un moment."
    default: failed(code)
    }
  }
}
