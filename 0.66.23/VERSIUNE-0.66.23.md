# Messenger 0.66.23 · Mesaje în așteptare și atașamente

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.23/Messenger-v0.66.23.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.23/SHA256SUMS-0.66.23.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.23)

## Mesaje care așteaptă reconectarea

În 0.66.22, când lipsea copia locală a unui atașament, mesajele următoare către același contact puteau rămâne blocate. Dacă fișierul era incomplet, aplicația putea chiar să marcheze transferul ca livrat.

Acum Messenger verifică la retrimitere dacă poate citi atașamentul și dacă dimensiunea corespunde celei înregistrate. Dacă verificarea eșuează, apare **Atașament indisponibil**. Celelalte mesaje pot pleca pe conexiunea disponibilă. Mesajul afectat rămâne în listă. Poți apăsa **Reîncearcă** dacă fișierul redevine disponibil. Dacă nu ai pus livrarea pe pauză, Messenger verifică din nou fișierul la reconectarea directă.

Această actualizare nu reconstituie fișiere șterse. Regulile de transport pentru Meshtastic rămân aceleași.

## Mesaje vocale, videoclipuri și fotografii

- Când oprești un mesaj vocal, alegi altul sau închizi conversația în timpul încărcării, răspunsul întârziat nu mai întrerupe noua redare. Dacă scrierea copiei temporare se termină după anulare, Messenger o șterge.
- Dacă generarea unei miniaturi video durează peste șase secunde, aplicația trece la următoarea cerere. Pentru a limita memoria ocupată, cel mult două cereri pot rămâne în lucru. O miniatură indisponibilă poate fi solicitată din nou când revine pe ecran. Poți deschide clipul și fără miniatură.
- O fotografie care nu poate fi decodată afișează un mesaj în chat și pe ecran complet. În galerie și înainte de trimitere apare un indicator de eroare.

## Verificări și instalare

Au trecut 789 de teste Flutter și 134 de teste JVM. Am verificat separat afișarea unei imagini PNG incomplete în conversație și pe ecran complet. Testele folosesc conexiuni simulate între clienți și răspunsuri întârziate ale componentelor Android. Instalarea și comunicarea între telefoane fizice rămân de verificat.

APK-ul Android are codul 6623 și aceeași cheie de test ca 0.66.22. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.23/VERSIUNE-0.64.5.md).
