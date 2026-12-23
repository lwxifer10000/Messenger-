# Messenger 0.66.121 · Pregătire locală

Android ARM64 · cod 6721 · versiune de test nepublicată

## Modificări

- La revenirea după cel puțin 15 secunde în fundal, Messenger verifică imediat mesajele. Dacă recepția prin evenimente funcționează, rețeaua este validată și există confirmări recente pentru rutele principale, aplicația evită o reconectare globală SimpleX. Schimbarea rețelei și semnele de eroare păstrează recuperarea normală.
- Un singur eveniment poate declanșa citirea mai multor pagini de mesaje restante. Fiecare trecere permite procesarea tuturor contactelor. Citirea suplimentară cere progres salvat și este limitată la trei treceri între două verificări periodice.
- Cererea listei de contacte SimpleX are un termen de 10 secunde. La depășirea lui, sincronizarea reîncearcă cu întârziere progresivă. Răspunsul întârziat nu înlocuiește lista curentă. Acest mecanism nu poate reporni singur o bibliotecă nativă complet blocată.
- În fundal, cu o rețea prezentă dar încă nevalidată de Android, temporizatorul SimpleX se activează cel mult o dată la 10 secunde. Un eveniment de validare poate relua imediat sincronizarea. Expedițiile în pauză, cele manuale și cele fără atașamentul necesar sunt omise la verificarea automată a încărcărilor.

## Validare

Scenariile din test/delivery_recovery_test.dart folosesc două instanțe ale aplicației la nivelul logicii de mesagerie, cu transporturi simulate și date sintetice. Se verifică revenirea din fundal, recuperarea paginilor în ordine, depășirea termenului unei cereri și validarea rețelei. Testul pentru cererea blocată folosește un termen redus la 200 ms.

Rămân de măsurat pe telefoane Android și GrapheneOS livrarea cu ecranul blocat, Doze, revenirea după terminarea procesului, schimbările între operatori și consumul în repaus. Android poate suspenda procesarea în fundal. Nu se promite recepția după oprirea forțată.

## Rezultate locale

- Analiza Flutter fără probleme. Toate cele 1.420 de teste Flutter și cele 78 de teste suplimentare au trecut. Verificarea preliminară Android a trecut 19 teste.
- Cele trei probe de revenire, paginare și cerere blocată au eșuat inițial pe 0.66.120. Pe 0.66.121 au trecut toate trei și proba rețelei nevalidate.
- În simulare, cele 51 de serii de câte 20 de mesaje s-au încheiat cu salvare, confirmare și citire, fără duplicate observate. Alte 84 de cicluri de întrerupere s-au încheiat cu cozile goale.
- Compilare Flutter AOT release verificată prin generarea app.so pentru ARM64. Fără asamblare completă Gradle, semnare sau publicare în această etapă.
