# Messenger 0.66.159

Android ARM64 · 6759 · Test

- În apelurile de grup, un lot audio fără confirmare locală după 70 ms poate fi retransmis prin conexiunea WebRTC deja deschisă și autorizată, cu același număr de secvență.
- Jurnalul plin permite temporar suprapunerea a până la 32 de înregistrări în timpul predării mesajelor brute pentru salvare.
- La erori repetate de citire sau rescriere, recepția reîncearcă la intervale crescătoare de până la cinci minute.
- Dacă accesul la cheie este temporar indisponibil, aplicația reia verificarea pachetelor în așteptare fără a ocoli blocarea.
- Jurnalul atribuie identificatori pachetelor eligibile într-o singură trecere, reducând rescrierile la procesarea pe pagini.
- Locația live filtrează variațiile GPS mici în funcție de precizie și păstrează actualizările periodice.

## Limite

Recomandăm actualizarea ambelor telefoane. Confirmările întârziate pot determina trafic suplimentar. Legăturile directe pot dezvălui adresa IP. Testele au folosit WebRTC local și degradarea simulată a conexiunii. Pot apărea pauze la schimbarea rețelei. Reluarea depinde de disponibilitatea serviciului Android și a stocării. Doze și consumul bateriei necesită verificări pe telefoane fizice.
