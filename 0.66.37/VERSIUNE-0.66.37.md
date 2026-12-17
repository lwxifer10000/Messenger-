# Messenger 0.66.37 pentru Android · SimpleX și apeluri

[APK de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.37/Messenger-v0.66.37.apk) · [SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.37/SHA256SUMS-0.66.37.txt) · [Surse Messenger](https://github.com/lwxifer10000/Messenger-/tree/v0.66.37) · [Surse SimpleX Chat 7.1.7](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7)

## Mesaje SimpleX

Pe Android **ARM64**, secțiunea **Conversații → Mesaje SimpleX** oferă mesaje text individuale prin protocolul SMP, folosind motorul oficial SimpleX Chat. Nu ai nevoie de o aplicație însoțitoare sau de un server MQTT. Funcția este opțională. Pe celelalte arhitecturi din APK rămân disponibile conversațiile obișnuite Messenger.

<p>
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.37/docs/simplex-0.66.37.png" width="247" alt="Activarea opțională SimpleX">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.37/docs/simplex-list-0.66.37.png" width="247" alt="Contacte și invitații SimpleX">
<img src="https://raw.githubusercontent.com/lwxifer10000/Messenger-/v0.66.37/docs/simplex-chat-0.66.37.png" width="247" alt="Mesaje cu starea Trimis releului">
</p>

*Capturile folosesc date simulate.*

1. Deschide secțiunea și alege un pseudonim. Numele de profil, agenda și istoricul existent din Messenger nu se importă automat.
2. Citește **Termeni și confidențialitate**. Motorul include configurația operatorilor SimpleX Chat și Flux. Apasă **Accept termenii și mă conectez** numai dacă ești de acord. În modul exclusiv radio, SimpleX este dezactivat.
3. Una dintre persoane apasă **Creează o invitație de unică folosință**. Trimite linkul copiat printr-un canal de încredere sau arată codul QR. Linkul copiat ajunge în clipboard. Nu îl publica.
4. Cealaltă persoană lipește invitația sau scanează codul și apasă **Acceptă invitația**. Pentru primul schimb lăsați ambele secțiuni deschise până apare contactul.
5. Atinge numele persoanei pentru a trimite mesaje. Pentru a reveni la conversațiile obișnuite, ieși din secțiunea SimpleX.

### Când celălalt telefon nu are internet

După stabilirea contactului, releul poate păstra temporar un mesaj criptat. **Trimis releului** confirmă predarea către server. **Livrat** apare când motorul raportează o confirmare de la destinatar. Dacă mesajul este încă în așteptare, redeschide secțiunea cu acces la internet. Destinatarul poate primi mesajul la reconectare, inclusiv după deconectarea expeditorului, în limita capacității și a perioadei de păstrare a releului.

Conexiunea este activă cât timp secțiunea rămâne deschisă și Android permite rularea aplicației. Ieșirea din secțiune oprește sesiunea. Pentru primire, redeschide secțiunea și conectează-te. Nu există încă notificări SimpleX permanente în fundal. Releele pot observa adrese IP, ore și volume de trafic. Nu există rutare Tor integrată în această versiune.

### Ce rămâne separat

- Această integrare acceptă invitații individuale de unică folosință și texte de până la 1.000 de unități UTF-16. Nu include încă adrese permanente, grupuri SimpleX, fișiere XFTP sau apeluri SimpleX.
- Istoricul SimpleX folosește o bază locală criptată, cu o cheie aleatorie protejată de baza Messenger. Copia de siguranță obișnuită Messenger nu oferă restaurarea profilului SimpleX. Dezinstalarea sau ștergerea datelor poate pierde definitiv contactele și mesajele SimpleX.
- Conversațiile obișnuite, grupurile, stațiile Meshtastic, SMS și apelurile își păstrează traseele. Un mesaj Messenger în așteptare nu este copiat automat în SimpleX. Pentru apelurile Messenger prin internet este necesar în continuare un releu comun MQTT cu TLS.

## Optimizări pentru apelurile Messenger

În modul **Automat**, cadrele HD mici pot fi trimise prin releul de internet la aproximativ 15 cadre pe secundă când întârzierea dus-întors este între 1 și 65 ms, după îndeplinirea condițiilor pentru HD. Când întârzierea crește, plafonul revine la 10 cadre pe secundă sau calitatea scade. Limita de trafic a rămas aceeași, dar un număr mai mare de cadre poate crește consumul efectiv de date. Modul **Economic** rămâne implicit la intrarea pe internet.

La capturarea vocii, aplicația evită o copie a fiecărui cadru audio aliniat în memorie. Cu microfonul dezactivat, codificatorul primește un tampon separat cu liniște. Calitatea percepută și economia de energie trebuie măsurate pe telefoane.

## Verificări și instalare

Au trecut 881 de teste Flutter și 191 de teste JVM. Analiza Dart nu a găsit probleme.

Am testat pe Linux, cu motorul oficial SimpleX Chat 7.1.7 și un server SMP local 6.5.0 protejat prin parolă. Testul Dart a trecut atât în interpretarea de dezvoltare, cât și după compilarea în cod nativ. Două profiluri de probă au schimbat o invitație, text cu diacritice și emoji și au marcat mesajul drept citit local. După oprirea destinatarului, expeditorul a transmis un mesaj și a primit confirmarea releului. Am oprit expeditorul, am repornit destinatarul și am verificat primirea textului.

Pe Android am verificat pachetul, arhitectura, biblioteca inclusă, semnătura și lista permisiunilor. Rămân de verificat pe telefoane instalarea, pornirea motorului ARM64, schimbul prin operatorii publici, scanarea QR cu camera fizică și apelurile prin 4G sau 5G. Nu au fost create profiluri de test pe releele publice.

APK-ul de test are codul 6637, aproximativ 95,4 MiB și aceeași cheie de test ca 0.66.36. Fă o copie de siguranță înainte de actualizare. Nu sunt necesare permisiuni Android noi sau servicii Google. Codul Flutter a fost recompilat. Pachetul păstrează modulul nativ Messenger neschimbat din 0.66.36 și resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle și instalarea fizică nu au fost verificate.

## Surse și reproducere

Motorul ARM64 este biblioteca nemodificată libsimplex.so din [SimpleX Chat v7.1.7](https://github.com/simplex-chat/simplex-chat/releases/tag/v7.1.7), distribuită sub [GNU AGPLv3](https://github.com/simplex-chat/simplex-chat/blob/v7.1.7/LICENSE). [Codul sursă corespunzător](https://github.com/simplex-chat/simplex-chat/archive/refs/tags/v7.1.7.tar.gz), [dependențele](https://github.com/simplex-chat/simplex-chat/tree/v7.1.7/docs/dependencies) și [interfața nativă](https://github.com/simplex-chat/simplex-chat/blob/v7.1.7/src/Simplex/Chat/Mobile.hs) sunt disponibile în proiectul original. Messenger este un proiect independent.

Înaintea compilării Android, rulează din rădăcina surselor Messenger comanda `bash tool/simplex/android.sh`. Scriptul verifică SHA-256 pentru APK-ul original și pentru bibliotecă, apoi instalează exclusiv biblioteca ARM64 în directorul jniLibs. Pentru testul Linux folosește biblioteca desktop cu dependențele asociate în LD_LIBRARY_PATH și un server SMP de test pe 127.0.0.1. Pune URI-ul SMP complet al serverului local într-un fișier privat, în afara depozitului. După rezolvarea dependențelor Flutter, rulează `dart --packages=.dart_tool/package_config.json tool/simplex/integration.dart /cale/libsimplex.so /cale/uri-privat`.
