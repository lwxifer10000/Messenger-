# Raportarea problemelor de securitate

Folosește raportarea privată GitHub Security Advisories dacă este activată în repository. Dacă lipsește, solicită responsabililor un canal confidențial înainte de a partaja detalii sensibile. Evită publicarea conversațiilor, cheilor, invitațiilor, adreselor de rețea, arhivelor de backup și jurnalelor brute.

Include versiunea exactă, versiunea Android, tipul instalării (actualizare sau instalare nouă), transportul, starea aplicației, pașii minimi pe date sintetice, rezultatele observate la ambele capete și diferența față de comportamentul așteptat. Separă primirea mesajului de afișarea notificării și întoarcerea confirmării.

## Verificări înainte de distribuire

- Compară sursa, dependențele fixate, permisiunile din manifestul final, arhitectura și bibliotecile native. Verifică licențele și alertele publicate pentru graful efectiv de dependențe.
- Rulează analiza, testele de livrare și restaurare, testele JVM și verificările pe dispozitive. Include modificări de rețea, proces terminat, destinatar blocat, spațiu insuficient și upgrade cu date sintetice.
- Verifică numele pachetului, certificatul și versiunea față de instalarea precedentă. Semnează separat de build-ul de verificare. Testează actualizatorul înainte de promovare. Un SHA-256 confirmă integritatea față de o referință de încredere, iar identitatea semnatarului necesită verificarea certificatului.
- Nu activa o suită experimentală fără verificare independentă. Documentează dependențele externe și efectul asupra confidențialității.

[Inventarul de bază](docs/Messenger-0.66.108.cdx.json) acoperă APK-ul semnat 0.66.108, 153 intrări din pubspec.lock, 9 declarații Gradle și 16 intrări binare din APK. Graful Gradle tranzitiv nu este inclus. Pentru o nouă lansare regenerează inventarul cu tool/release_inventory.py și opțiunea --runtime pe raportul fullReleaseRuntimeClasspath. Inventarul nu certifică absența vulnerabilităților.
