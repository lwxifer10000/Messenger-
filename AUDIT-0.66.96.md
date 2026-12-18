# Messenger 0.66.96 · Verificări și limite

Versiune de test pentru Android 12+ ARM64. Previzualizările listei în [tema închisă](docs/messenger-0.66.96-list-dark.png) și în [tema deschisă](docs/messenger-0.66.96-list-light.png) provin din interfața Flutter și folosesc date fictive. Nu am instalat pachetul pe telefoane fizice.

## Cum se actualizează lista

[Lista de conversații](lib/ui/views/chat_list_view.dart) și [antetul chatului](lib/ui/views/conversation_view.dart) folosesc [același indicator](lib/ui/components/session_key_badge.dart). Cheia apare când verificarea locală confirmă o sesiune Signal validă pentru identitatea salvată și înregistrarea inițierii acesteia cu o precheie postcuantică de unică folosință. Cele două telefoane pot confirma starea în momente diferite. [Detaliile verificării locale](AUDIT-0.66.95.md) și [mecanismul de actualizare a sesiunilor existente](AUDIT-0.66.94.md) sunt neschimbate.

Rândurile aflate pe ecran și în apropierea acestuia verifică starea locală când apar în listă. Notificarea unei schimbări de sesiune pentru un singur contact actualizează rândul respectiv. La revenirea în aplicație se verifică din nou sesiunile. Pictograma rămâne ascunsă pentru grupuri, cereri de contact, conflicte de identitate, aplicația blocată și verificări nereușite.

Afișarea listei nu necesită schimburi de chei suplimentare, mesaje către contacte sau permisiuni noi. O cheie absentă nu dovedește că mesajele sunt necriptate. Identitatea verificată prin QR, starea de livrare și criptarea apelurilor se evaluează separat.

## Teste și pachet

- [Testele interfeței](test/session_key_badge_test.dart) verifică actualizarea fără deschiderea chatului, rezultate întârziate, schimbări de identitate, blocare, căutare, conversații fixate și arhivă. O listă de 83 de conversații verifică derularea, păstrarea căutării, numele lungi și contorul de mesaje necitite pe un ecran îngust.
- Analiza statică Dart a trecut. Au trecut **1.160 teste Flutter** și **46 de teste JVM**. Aceste verificări interne nu înlocuiesc un audit criptografic independent.
- Am recompilat codul Flutter AOT pentru ARM64. Am verificat că modulul Android Java/Kotlin, resursele, bibliotecile native de criptografie și permisiunile sunt identice cu cele din 0.66.95. Am verificat semnătura, arhitectura, versiunile și absența componentelor de telefonie.

APK de 73.015.398 octeți

SHA-256 al APK-ului `8f564ac461afe9fb1a1172c9c5130cd4b5a209609bfb5f6ffb57c257a39ef742`

SHA-256 al certificatului `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6`
