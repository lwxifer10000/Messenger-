# Messenger 0.66.162

Android ARM64 · 6762 · Test

- Apelurile de grup adaptează timpul de așteptare pentru audio la întârzierea retransmiterilor, inclusiv când se pierd pachete.
- La revenirea cheii, Messenger reia procesarea pachetelor blocate în fundal și a mesajelor sigilate amânate la pornire.
- În timpul unei rafale de mesaje, sosirile noi păstrează cel mai apropiat termen de procesare.
- Jurnalul se compactează mai rar când există fragmente de fișiere în așteptare.
- Live Location solicită confirmarea criptată a poziției pe ruta locală. În lipsa ei, poate încerca o dată ruta de internet permisă.
- Ritmul actualizărilor și vechimea poziției locale folosesc timpul scurs, independent de schimbarea orei telefonului.
- Dacă citirea GPS nu răspunde în trei secunde, aplicația poate relua citirile fără să aștepte rezultatul blocat.

## Limite

Actualizați ambele telefoane pentru confirmarea locală și recuperarea audio adaptivă. Versiunile anterioare pot primi poziția fără să trimită confirmare. Trimiterea prin internet nu garantează recepția. Activați ora automată pentru ca telefoanele să poată verifica vechimea pozițiilor. Android poate limita activitatea în fundal. Testele de laborator nu măsoară autonomia pe telefoane fizice.
