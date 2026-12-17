# Test local pentru negocierea WebRTC

Testul folosește doi participanți WebRTC pe aceeași mașină Linux. Sunetul și cadrele 1280 × 720 sunt sintetice. Descrierile SDP trec prin codul Kotlin al aplicației în ambele direcții. Testul verifică SDP complet, adrese primite separat, politica LAN, politica pentru internet și un răspuns STUN sintetic de la un serviciu temporar pe interfața loopback.

Sunt necesare o interfață locală cu adresă privată, socketuri UDP, Node.js, Java 17+ și clasele Kotlin deja compilate pentru aplicație. Configurează `MESSENGER_TEST_CLASSPATH` pentru directorul de clase Android al aplicației, biblioteca standard Kotlin, JAR-ul Flutter pentru Android și clasele WebRTC din `libs/shadow-all.jar` ale pachetului Android prefixed. Folosește căi absolute și separatorul de clasă Linux. Din rădăcina proiectului rulează

```bash
work=$(mktemp -d)
npm install --prefix "$work" --ignore-scripts --no-audit --no-fund @roamhq/wrtc@0.10.0
export NODE_PATH="$work/node_modules"
export ICE_TEST_CP="$work:$MESSENGER_TEST_CLASSPATH"
javac -cp "$ICE_TEST_CP" -d "$work" tool/webrtc/SessionFilter.java
node tool/webrtc/local.cjs
```

Scriptul nu apelează persoane, nu accesează microfonul sau camera fizică și nu publică descrieri SDP. El stabilește trei conexiuni de date și trei conexiuni media locale. Verifică recepția audio și video în ambele sensuri. Numărul de cadre afișat este un contor de test, fără semnificație de FPS. Testul nu verifică serviciul Android, conectivitatea operatorului, serviciul Cloudflare sau un cont TURN.

Pentru măsurarea cadrelor HD decodate local, rulează și comanda de mai jos cu același mediu.

```bash
node tool/webrtc/local.cjs --hd
```

Varianta HD încearcă să furnizeze 60 de cadre sintetice 1280 × 720 pe secundă. După conectare, numără numai cadrele decodate la 1280 × 720 în fiecare sens timp de cinci secunde și împarte fiecare număr la durata reală. Testul verifică și prezența parametrului Opus în descrierile locale. Limita de performanță a unui telefon trebuie măsurată pe dispozitiv.
