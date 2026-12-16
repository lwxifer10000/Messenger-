# Messenger 0.66.26 · Recuperarea textelor după repornire

[APK Android de test](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.26/Messenger-v0.66.26.apk) · [Sume SHA-256](https://raw.githubusercontent.com/lwxifer10000/Messenger-/downloads/0.66.26/SHA256SUMS-0.66.26.txt) · [Cod sursă](https://github.com/lwxifer10000/Messenger-/tree/v0.66.26)

## Dacă Android închide Messenger în timpul importului

În 0.66.25, serviciul Android ștergea coada după citire. Dacă procesul se oprea înainte ca Messenger să salveze textele în istoricul criptat, se puteau pierde inclusiv mesaje pentru care văzuseși deja o notificare.

În 0.66.26, serviciul păstrează pe disc textele noi pe care le-a decriptat și le-a pus în coada de fundal. Copia locală este criptată. Fiecare mesaj primește un identificator aleatoriu folosit doar pe telefon. Confirmarea este locală și nu transmite expeditorului o confirmare de citire.

| Momentul întreruperii | Ce se întâmplă la următoarea pornire |
| --- | --- |
| Înainte de salvarea textului în istoric | Messenger încearcă din nou să importe textul. |
| După salvare, înainte de confirmarea locală | Messenger recunoaște mesajul după expeditor și identificator. Evită o a doua copie, o nouă alertă și o nouă incrementare a contorului. |
| După confirmare | Messenger omite înregistrarea confirmată și continuă cu cele rămase. |
| În timpul adăugării ultimei înregistrări în fișier | Messenger elimină fragmentul incomplet de la final și păstrează înregistrările întregi. Fragmentul lipsă nu poate fi reconstruit. |

Aplicația marchează confirmările individual, fără să rescrie toată coada la fiecare mesaj. La o eroare de salvare, o copie deja înregistrată în coadă rămâne disponibilă pentru reîncercare. Dacă telefonul a rămas fără spațiu, eliberează spațiu și repornește Messenger fără să ștergi datele aplicației.

## Limite

- Protecția acoperă textele noi de chat direct și de grup procesate de serviciul Android în fundal. Coada veche rămâne lizibilă. Versiunea nu poate recupera texte pierdute înainte de actualizare.
- Atașamentele, apelurile, pachetele brute, canalele radio Meshtastic și SMS/MMS își păstrează mecanismele existente.
- Serviciul trebuie să fi primit și stocat mesajul. Coada locală are cel mult 2.000 de înregistrări. Oprirea forțată a aplicației întrerupe recepția. Lipsa spațiului, ștergerea datelor sau deteriorarea fișierelor pot împiedica recuperarea.

## Verificări

Au trecut 800 de teste Flutter și 159 de teste JVM. Analiza Dart a trecut fără probleme. Într-un test am umplut coada cu 2.000 de înregistrări, am confirmat 1.000 dintre ele și am adăugat una nouă. La redeschiderea fișierului, serviciul a recuperat exact cele 1.001 înregistrări rămase, în ordine. Alte teste au simulat o eroare de scriere în istoric, întreruperea după salvare și un fragment incomplet la finalul fișierului. Am verificat semnătura APK-ului și am comparat manifestul Android cu cel din 0.66.25.

### Probe rămase pe dispozitive

Pe două telefoane, trimite texte numerotate într-o conversație directă și într-un grup, cu Messenger în fundal pe telefonul destinatar. După apariția alertelor, redeschide aplicația și întrerupe procesul în timpul importului. La repornire, compară textele și verifică dacă apar copii sau alerte repetate. Repetă cu blocarea aplicației activată.

## Instalare

APK-ul Android are codul 6626 și aceeași cheie de test ca 0.66.25. Fă o copie de siguranță înainte de actualizare. Dezinstalarea șterge datele locale.

Actualizarea nu adaugă permisiuni sau servicii Google. Codul Kotlin, Java și Flutter este recompilat. Pachetul păstrează resurse și biblioteci precompilate din Ripplo 0.64.0. Compilarea integrală prin Gradle rămâne de verificat. Vezi [metoda de compilare](https://github.com/lwxifer10000/Messenger-/blob/v0.66.26/VERSIUNE-0.64.5.md).
