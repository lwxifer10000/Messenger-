# Model de amenințări Messenger — prima etapă Ultra

Activele protejate sunt identitatea, sesiunile, istoricul, atașamentele, localizarea, datele apelurilor, arhivele și relațiile dintre contacte. Limitele de încredere sunt procesul Android, stocarea locală, puntea nativă, dispozitivul corespondent, transporturile intermediare și aplicațiile externe.

| Situație | Control și verificare | Limită rămasă |
|---|---|---|
| Pierderea ambelor confirmări locale | După un timeout direct, savedCheckV1 întreabă despre ID. savedV1 necesită identitatea contactului și dovada stocării din partea aplicației pereche. ACK-ul de transport singur nu finalizează această cale | Necesită capabilitatea savedV1, o rută locală și un peer cooperant. Confirmarea nu atestă citirea de către o persoană |
| Mesaj repetat pe rute diferite | Se păstrează ID-ul și se caută rândul expeditorului. Confirmarea SMP este distinctă de acceptarea la releu | Un releu poate întârzia traficul. Ora, volumul și IP-ul pot fi observabile |
| Stocare temporar indisponibilă | Inbox local criptat, reprogramare pe termenul cel mai apropiat, jurnalizarea confirmării înainte de expediere | Dacă prima scriere a inboxului eșuează, recuperarea poate depinde de expeditor. Nu există garanție de stocare pe un disc indisponibil |
| Link potențial înșelător | Inspecție locală a schemei, domeniului, caracterelor mascate și extensiei. Se cere acordul înaintea încărcării unui link semnalat în chat | Poate produce alarme false și poate omite fraude. Nu inspectează destinația finală după redirect, fișierul sau reputația. Accesarea poate dezvălui IP-ul |
| Compromiterea unui membru sau dispozitiv | Verificare identitate și stare locală a sesiunilor, control al datelor din backup | Nicio garanție pentru sesiunile dintre terți, un sistem compromis, copii externe sau capturi ale participanților |
| Schimbarea rețelei | Teste de failover pe SMP privat și stări WebRTC controlate. Modul exclusiv TURN nu trebuie relaxat | Doze, lipsa unui relay, oprirea forțată sau politici OEM pot întrerupe serviciul |

Nu se asumă anonimat, livrare universală sau ștergere fizică garantată. Session, Tor, Nostr, profiluri noi, roluri extinse, seifuri alternative și acces extern AI necesită model separat înainte de activare. Nu transmite automat conținut către servicii de analiză.
