# Messenger 0.66.107

Android 12 sau mai nou · ARM64 · cod 6707 · aceeași cheie de test ca la 0.66.106

[APK semnat](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.107/Messenger-v0.66.107-arm64-v8a.apk) · [Surse](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.107/Messenger-0.66.107-surse.zip) · [SHA-256](https://github.com/lwxifer10000/Messenger-/releases/download/v0.66.107/SHA256SUMS-0.66.107.txt)

## Cum citești simbolurile din chat

Într-o conversație individuală acceptată, cele trei simboluri apar lângă nume, într-un chenar cu separatoare. Ține apăsat pe fiecare simbol pentru explicație. Apasă pe nume pentru detaliile contactului. Informațiile despre conexiune rămân sub nume.

| Simbol | Verde | Alte stări |
|---|---|---|
| Bifă | Identitatea a fost verificată local prin cod QR, verificare manuală sau de proximitate. | Semnul întrebării portocaliu indică o identitate neverificată. Alerta roșie indică un conflict de identitate și suspendă ambele confirmări de sesiune. Verifică identitatea cu persoana respectivă înainte de a continua. |
| Scut | Motorul Signal a observat date Triple Ratchet (SPQR) la trimitere și la primire în sesiunea protejată. | Gri cu semnul întrebării cât timp lipsesc dovezi. Portocaliu cu alertă când un mesaj observat nu a inclus date SPQR. |
| Cheie | Schimbul autentificat al sesiunii a folosit o precheie postcuantică de unică folosință. | Gri cât timp telefonul nu are confirmarea utilizării precheii. |

Confirmările sunt independente. După repornire, scutul poate rămâne gri până la un nou schimb în ambele sensuri, inclusiv atunci când cheia este verde. Un simbol gri nu înseamnă că mesajul a fost transmis în clar.

În grupuri apar scutul și cheia. Fiecare devine verde numai dacă există confirmarea corespunzătoare pentru fiecare membru din lista locală, în sesiunile telefonului tău. Acest telefon nu poate verifica sesiunile dintre alți membri.

Lista de conversații, inclusiv Fixate, Arhivate, cereri și rezultate filtrate, nu afișează indicatorii pe avatar sau lângă nume și nu interoghează sesiunile. Bifele de livrare și citire ale mesajelor își păstrează semnificația.

## Actualizare

În 0.66.106 deschide **Setări → Sistem → Actualizări și informații → Verifică acum**. Confirmă instalarea în Android fără a dezinstala Messenger. Păstrează o copie criptată și codul de recuperare separat. Versiunea păstrează identificatorul aplicației, schema bazei de date, mecanismul de actualizare și protocoalele existente.

| Verificare | Rezultat |
|---|---|
| Pachet | `org.meshchat.messenger` · cod 6706 → 6707 · aceleași permisiuni |
| SHA-256 APK | `c00c67d2237189af77ed7e0de6ab26a0ee5d040f0c5f9113030321ba637a90d0` |
| SHA-256 certificat | `9fec8def5509917e6a1abb0a018e56691df9f3e034ae832ffd2204306fb532d6` |
| Interfață | [Teste de chat](test/session_key_badge_test.dart) cu stări simulate, schimbarea contactului, evenimente întârziate, revenire din fundal și grupuri de până la 20 de persoane. Cele șase stări în două teme au corespuns pixel cu pixel previzualizărilor capsulei, la scară 3×. |
| Motor Signal | [Teste JVM cu libsignal](android/app/src/test/java/io/github/nahida4479/ripplo/crypto/SignalPostQuantumTest.kt) pentru schimb în ambele sensuri, mesaje alterate, utilizarea precheii, reluare și resetare |
| Flutter | Analiză fără probleme, formatare verificată, 1.221 teste trecute |
| Comparație cu 0.66.106 | Din cele 16 fișiere DEX și biblioteci native, doar codul Flutter compilat (`libapp.so`) și-a schimbat amprenta. Semnătura APK v3 a fost validată. |
| Gradle | ARM64 fullRelease, 268 de teste JVM fără erori sau teste omise. Lint a raportat 0 erori, 62 de avertismente și 3 sugestii, aceleași totaluri ca la 0.66.106. |
| GitHub Actions | [Compilare ARM64 și teste JVM](https://github.com/lwxifer10000/Messenger-/actions/runs/50411692607) pe sursele din 0d10d89, fără cheia de semnare. Modificările ulterioare sunt teste și documentație. |

## Limite

Nu a fost disponibil un telefon Android pentru instalarea peste 0.66.106 sau pentru un apel și un schimb real de mesaje între două dispozitive. Verificările automate ale sesiunilor folosesc identități de test. Starea unui anumit contact poate fi stabilită numai pe telefonul utilizatorului.
