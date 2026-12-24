# Messenger 0.66.140 · Test

Android 12+ · ARM64 · 6740 · cheie de test

- SimpleX păstrează temporar până la 128 de mesaje autentificate când jurnalul nu poate fi scris și amână preluarea la atingerea limitei. Oprirea procesului înainte de salvare poate necesita retransmitere.
- Conversațiile își refac previzualizarea și numărul de necitite după erori de salvare, inclusiv pentru mesaje sosite în ordine inversă.
- În apelurile de grup, imaginea blocată a unui participant dispare până la primirea unui cadru nou. Sunetul rămâne independent.
- Comenzile de pornire și oprire a camerei de grup au limite de timp și permit reîncercarea după o eroare.
- Invitațiile SimpleX neacceptate permit verificări mai rare în fundal când funcționează ascultarea evenimentelor.
- Modul Economic reduce activitatea rețelei locale când Messenger este în fundal și ecranul este aprins, cu excepții pentru apeluri și transferuri active.
- Dacă treci de la 0.66.133 sau mai vechi, salvează separat conținutul dorit din Secure Vault înainte de actualizare. Începând cu 0.66.134, conținutul vechi rămâne criptat pe dispozitiv, fără acces din aplicație.
