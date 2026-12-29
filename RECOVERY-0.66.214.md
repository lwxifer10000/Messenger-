# Recuperarea conexiunilor în Messenger 0.66.214

Un contact verificat și un proxy Tor funcțional nu garantează existența unei rute SimpleX. În lipsa unei rute comune, cele două telefoane nu pot transmite semnalizarea unui apel prin internet. Permisiunea pentru conexiuni directe este separată de disponibilitatea lor.

## Ce verifică aplicația

- La încărcare și la reparare, o rută principală veche poate coexista cu o asociere salvată. Pentru a adăuga o rută de rezervă, trebuie să coincidă identitatea verificată, conexiunea și contactul nativ. Aplicația păstrează poziția de citire și istoricul. Nu deduce identitatea din nume sau din ordinea contactelor.
- Când există mesaje în așteptare, Messenger recitește periodic indexul local pentru contactele fără rută. O legătură locală autentificată poate negocia o asociere dacă profilul permite descoperirea. Schimbarea operatorului nu acordă permisiuni noi.
- Confirmarea recentă necesită răspunsul telefonului la o verificare sau o confirmare de livrare autentificată. O rută detectată permite prima trimitere. Nu dovedește livrarea. O verificare automată a unei asocieri recuperate poate trimite un cadru de control criptat în prim-plan, fără textul conversației. Nu se face în Maximum Privacy.
- Indicatorul PQXDH privește dovada utilizării unei prechei unice. În instantaneul nativ SignalEvidence, bitul 5 indică sesiunea validă, bitul 4 dovada precheii, iar observațiile SPQR sunt independente. Nu se schimbă protocolul sau cheile pentru a modifica indicatorul.

## Dacă lipsesc toate căile de comunicare

Păstrați contactul și conversația. Cu ambele telefoane în apropiere, permiteți conexiunile locale dacă profilul ales le acceptă și folosiți diagnosticarea conversației. La distanță, dacă lipsește orice asociere recuperabilă, generați o singură invitație online nouă în Adaugă contact și comunicați-o privat celuilalt telefon. Un cod de verificare a identității nu este o invitație online.

Testele cu telefoane simulate și server local nu măsoară disponibilitatea operatorilor mobili. Verificarea fizică presupune două telefoane cu aplicația actualizată, date mobile pe rețele diferite, trei mesaje, confirmări de primire și apeluri în ambele direcții.
