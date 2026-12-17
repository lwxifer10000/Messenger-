# Verificări tehnice pentru Messenger 0.66.68

## Cameră și fluxuri video

WebRTC poate prefera un interval cu limita inferioară mică pentru expunere chiar când Camera2 oferă și 60 FPS fix. Aceasta este o explicație posibilă pentru observația de 30–31 FPS pe telefon. Confirmarea necesită măsurători pe dispozitiv.

- Aplicația verifică separat formatul 1280 × 720 și intervalele de expunere automată acceptate în sesiuni Camera2 normale. Pentru 60 FPS preferă intervalul cu pragul inferior cel mai ridicat. Nu activează moduri speciale de filmare cu încetinitorul.
- Sesiunea rapidă transmite texturile către WebRTC. Transformarea pentru senzor și orientarea afișajului sunt separate de oglindirea opțională a propriei previzualizări. Dacă sesiunea eșuează sau camera nu mai livrează cadre, se încearcă o revenire la captură standard de cel mult 30 FPS.
- Adaptarea fluxului folosește măsurători consecutive de procesor și bandă. Treapta de 45 FPS permite recuperarea parțială când banda este insuficientă pentru 60. Rata reală este influențată și de controlul de congestie WebRTC.
- [Testul local WebRTC](tool/webrtc/README.md) a folosit doi participanți Linux și conținut sintetic. În trei probe bidirecționale HD am obținut 59,8 și 60,0 FPS, 59,4 și 59,4 FPS, respectiv 59,8 și 60,0 FPS la decodare. Aceste probe nu accesează camere Android și nu măsoară o rețea mobilă reală.

## Miniaturi

Accesul automat se limitează la linkurile video recunoscute. Aplicația elimină parametrii de urmărire din cererile automate, limitează destinațiile pentru redirecționări și verifică adresa IP înainte de deschiderea conexiunii HTTPS. Sunt permise maximum două încărcări simultane. Memoria temporară a previzualizărilor păstrează până la zece intrări, limitate la 4 MiB de imagini, cu valabilitate de zece minute.

După salvarea unui videoclip primit în flux, Android extrage un cadru la scară redusă din documentul asociat transferului. Flutter ignoră rezultatul dacă oferta s-a schimbat. Eșecul decodării miniaturii nu modifică starea transferului.

## Comenzile playerelor

- [Testul local al paginilor video](tool/player/README.md) redă HTML-ul produs de clasele Kotlin în Chromium. Cererile furnizorilor sunt interceptate și înlocuite cu răspunsuri locale de test. Am verificat că bara Messenger ocupă un rând separat, pauza, sunetul, derularea și comenzile de pornire și repetare TikTok. Capturile cu peisaje sunt ilustrații de test.
- Documentația [playerului TikTok](https://developers.tiktok.com/doc/embed-player) descrie comenzile de sunet, repetare și ascundere a barei standard. Nu oferă comutatoare separate pentru fiecare acțiune socială.
- [Parametrii YouTube](https://developers.google.com/youtube/player_parameters) permit ascunderea comenzilor standard și preferințe de limbă. Parametrul de reducere a siglei este depreciat, iar restricționarea recomandărilor nu le elimină complet. [API-ul YouTube](https://developers.google.com/youtube/iframe_api_reference) permite observarea schimbării calității. Selectarea forțată a unei rezoluții sau a unei piste audio în română nu este disponibilă prin acest API.

## Rezultate și limite

Analiza statică Dart a trecut. Au trecut 1 000 de teste Flutter, 248 de teste JVM și două teste suplimentare de randare Flutter cu date simulate. Am verificat APK-ul ARM64 cu versiunea 6668 și minimum Android 12, semnătura de test neschimbată, manifestul și alinierea bibliotecilor. Pachetul combină cod Flutter AOT și DEX recompilat cu resursele și bibliotecile native ale versiunii anterioare. Verificarea DEX nu a identificat Firebase sau Google Play Services.

Nu am avut două dispozitive fizice Android pentru verificarea camerei Pixel 10a, a rețelelor Wi-Fi și mobile, a fișierelor salvate prin selectorul Android ori a redării și miniaturilor furnizate în timp real de YouTube și TikTok. Nu am repetat testul transferului de 2 GB din [0.66.67](AUDIT-0.66.67.md). În această versiune am verificat generarea miniaturii după confirmarea salvării.
