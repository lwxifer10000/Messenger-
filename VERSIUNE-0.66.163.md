# Messenger 0.66.163

Android ARM64 · 6763 · Test

- Jurnalul Android păstrează locuri pentru pachete de mesagerie și control când fragmentele de fișiere umplu coada.
- Dacă lipsește o confirmare internă, după 60 de secunde procesarea poate continua cu alte mesaje. Înregistrarea neconfirmată rămâne disponibilă pentru recuperare.
- La apelurile de grup, fereastra audio ține cont și de latența rutei de rezervă.
- Live Location verifică pornirea întârziată și trimite oprirea către contact independent de răspunsul serviciului Android.
- Citirile GPS sunt reluate gradual după erori temporare, în limita a patru reîncercări consecutive.
- Messenger păstrează o referință de timp locală la schimbarea orei și indică pozițiile fără confirmare locală.
- O măsurare GPS identică și încă valabilă se poate confirma local fără trimitere suplimentară prin internet și fără prelungirea valabilității.

## Limite

Actualizați ambele telefoane. Când latența este mare, recuperarea audio poate crește timpul până la redare. Păstrați ora automată activată. Dacă ceasurile diferă deja la pornire și Android nu oferă ora rețelei sau a sateliților, pozițiile pot fi respinse. Trimiterea prin internet nu confirmă recepția. Restricțiile Android pot întârzia activitatea în fundal. Testele de laborator nu măsoară autonomia pe telefoane fizice.
