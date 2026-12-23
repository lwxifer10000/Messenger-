# Messenger Signature · revizia interfeței

Bază de comparație [0.66.117](https://github.com/lwxifer10000/Messenger-/tree/v0.66.117). Inventarul static acoperă 74 de fișiere. Tabelul indică numărul de callbackuri și de utilizări ale componentelor comune găsite în cod, inclusiv în ramuri condiționale. O listă dinamică poate genera mai multe acțiuni. „Direct” indică modificări locale. „Inventar” include și ecranele care moștenesc stilurile comune.

## A doua trecere

- Meniurile mesajelor și conversațiilor folosesc RMenuAction. Culoarea de pericol este rezervată acțiunilor distructive.
- Selecția de membri și de mesaje folosește RSelectionMark. Selectorul tehnic radio și câmpurile de text folosesc aceeași ramă. Indicatorul de stare din Setări folosește RChip.
- Selectoarele din monitor, radar și reacții folosesc aceeași pereche de culori pentru fundal și text. Bifa din monitor arată profilul aplicat, iar fundalul marchează alegerea curentă.
- Pe spații înguste, acțiunile din dialoguri se așază vertical, în ordinea inițială. Verifică prin `flutter test test/ui/signature_controls_test.dart`.
- Acțiunile pentru atașamente, linkuri, locație și transfer au feedback vizual și contrast adaptat temei. Pe hartă, atribuirea este în stânga sus, separat de scară și zoom.

## Trasee păstrate

- Conversații → căutare, cereri, coadă, arhivă, fixare, selecție, contact, grup, atașamente, locație, răspunsuri, reacții și acțiuni administrative.
- Apeluri → filtre, istoric, reapelare, comenzi individuale și de grup, consimțământ și bibliotecă.
- Contacte → descoperire, radar, QR, verificare, invitații și profil.
- Setări → profil, aspect și securitate, conversații, apeluri, notificări, backup, avansate. În Avansate rămân rețeaua, radio, alimentarea, actualizările și opțiunile de dezvoltare în condițiile existente.
- Ecrane condiționale → onboarding, permisiuni, blocare, seif, restaurare, dialoguri de confirmare și erori.

## Reproducere

Rulează `flutter test test/views/signature_layout_test.dart test/views/signature_menus_test.dart` pentru contrast și redimensionare, apoi `flutter test` pentru comparația cu imaginile din test/goldens și regresii. Folosește Flutter 3.50.1 și mediul CI. Imaginile sunt ale widgeturilor reale cu date sintetice. Scena de dezvoltare poate afișa avertismentul de criptare al acesteia. Sistem folosește luminozitatea platformei. Nu există capturi pentru fiecare combinație de stare, meniu, profil și hardware. Inventarul nu certifică toate interacțiunile. Rămân de verificat pe dispozitive TalkBack, tastaturile reale, pliabilele, redarea media, permisiunile și performanța.

| Fișier | Widgeturi și desen | Callbackuri | Componente comune | Revizie |
|---|---|---:|---:|---|
| [avatar_widget.dart](lib/ui/avatar_widget.dart) | Avatar | 0 | 0 | inventar |
| [add_contact_sheet.dart](lib/ui/components/add_contact_sheet.dart) | AddContactSheet, _Viewfinder | 9 | 15 | inventar |
| [animated_symbol.dart](lib/ui/components/animated_symbol.dart) | EmojiMotion, _Expression | 1 | 0 | inventar |
| [app_icon.dart](lib/ui/components/app_icon.dart) | AppIcon, ScrollCenter, Narrow, Nudge | 0 | 0 | inventar |
| [backup_card.dart](lib/ui/components/backup_card.dart) | BackupCard | 21 | 18 | direct |
| [bluetooth_radar.dart](lib/ui/components/bluetooth_radar.dart) | BluetoothRadar | 5 | 5 | direct |
| [call_controls.dart](lib/ui/components/call_controls.dart) | CallControls, CallButton, CallGlyph, _CallPainter | 1 | 0 | inventar |
| [call_overlay.dart](lib/ui/components/call_overlay.dart) | CallOverlay, _CallClock, _VideoStatus, _Frame | 11 | 0 | direct |
| [call_routes.dart](lib/ui/components/call_routes.dart) | CallRoutes | 4 | 6 | inventar |
| [chat_document.dart](lib/ui/components/chat_document.dart) | DocumentBubble, DirectFileBar | 8 | 5 | direct |
| [chat_links.dart](lib/ui/components/chat_links.dart) | LinkedMessage, _LinkCard | 2 | 0 | direct |
| [chat_media_viewer.dart](lib/ui/components/chat_media_viewer.dart) | ChatMediaViewer | 2 | 1 | inventar |
| [chat_tools.dart](lib/ui/components/chat_tools.dart) | EmojiSheet, AnimatedSymbol, GroupAuthor, ChatActions, GroupOptions | 14 | 15 | direct |
| [chat_video.dart](lib/ui/components/chat_video.dart) | VideoBubble, ChatVideoViewer | 5 | 2 | inventar |
| [composer_panel.dart](lib/ui/components/composer_panel.dart) | ComposerGlyph, _GlyphPainter, ComposerButton, ComposerPanel, _RecentTile | 5 | 0 | direct |
| [confirm_sheet.dart](lib/ui/components/confirm_sheet.dart) | ConfirmSheet | 2 | 3 | inventar |
| [connection_diagnostics.dart](lib/ui/components/connection_diagnostics.dart) | ConnectionDiagnostics | 4 | 7 | direct |
| [contact_internet.dart](lib/ui/components/contact_internet.dart) | ContactInternet | 3 | 6 | inventar |
| [fractional_text_and_section_head.dart](lib/ui/components/fractional_text_and_section_head.dart) | FracText, SectionHead | 0 | 0 | inventar |
| [friend_dial.dart](lib/ui/components/friend_dial.dart) | TurnHint, FriendDial, _Face | 1 | 0 | inventar |
| [group_call.dart](lib/ui/components/group_call.dart) | GroupOverlay, _Library | 27 | 28 | inventar |
| [group_moderation.dart](lib/ui/components/group_moderation.dart) | _EditField | 10 | 9 | inventar |
| [location_sensors.dart](lib/ui/components/location_sensors.dart) | suport | 0 | 0 | inventar |
| [location_sheet.dart](lib/ui/components/location_sheet.dart) | LocationBubble, AttachmentSheet | 6 | 7 | direct |
| [lock_overlay.dart](lib/ui/components/lock_overlay.dart) | LockOverlay | 1 | 1 | inventar |
| [message_receipt.dart](lib/ui/components/message_receipt.dart) | MessageReceipt, _ReceiptPainter | 0 | 0 | inventar |
| [new_chat_sheet.dart](lib/ui/components/new_chat_sheet.dart) | NewChatSheet | 5 | 7 | direct |
| [offline_atlas.dart](lib/ui/components/offline_atlas.dart) | AtlasPainter | 0 | 0 | inventar |
| [outbox_sheet.dart](lib/ui/components/outbox_sheet.dart) | OutboxSheet | 5 | 7 | inventar |
| [portraits.dart](lib/ui/components/portraits.dart) | Portrait, CharacterAvatar | 0 | 0 | inventar |
| [privacy_prompt.dart](lib/ui/components/privacy_prompt.dart) | suport | 2 | 3 | inventar |
| [private_route_card.dart](lib/ui/components/private_route_card.dart) | PrivateRouteCard, _NostrBackupCard, _PeerCard, _BriarCheck, _BriarPhoto, _BriarRoom | 34 | 35 | inventar |
| [private_vault_view.dart](lib/ui/components/private_vault_view.dart) | VaultPage | 14 | 19 | inventar |
| [qr_scanner.dart](lib/ui/components/qr_scanner.dart) | QrScanner | 0 | 0 | inventar |
| [radar.dart](lib/ui/components/radar.dart) | ChatRadar | 5 | 5 | direct |
| [radio_alerts.dart](lib/ui/components/radio_alerts.dart) | RadioShortcut, RadioArrivalView, RadioAlertSettings | 8 | 13 | inventar |
| [radio_atlas.dart](lib/ui/components/radio_atlas.dart) | RadioAtlas | 11 | 11 | direct |
| [radio_channels.dart](lib/ui/components/radio_channels.dart) | RadioChannels | 7 | 13 | inventar |
| [radio_chat.dart](lib/ui/components/radio_chat.dart) | RadioChat | 23 | 31 | direct |
| [radio_health.dart](lib/ui/components/radio_health.dart) | RadioHealthView | 2 | 7 | direct |
| [radio_history.dart](lib/ui/components/radio_history.dart) | RadioHistoryView | 8 | 12 | inventar |
| [radio_layout.dart](lib/ui/components/radio_layout.dart) | RadioSheet | 1 | 2 | inventar |
| [radio_metrics.dart](lib/ui/components/radio_metrics.dart) | RadioMetrics, _Series | 0 | 2 | inventar |
| [radio_photo_card.dart](lib/ui/components/radio_photo_card.dart) | PhotoTile, RadioPhotoCard | 1 | 2 | inventar |
| [radio_survey.dart](lib/ui/components/radio_survey.dart) | RadioSurvey | 5 | 7 | inventar |
| [recovery_window.dart](lib/ui/components/recovery_window.dart) | suport | 0 | 0 | inventar |
| [relay_consent.dart](lib/ui/components/relay_consent.dart) | suport | 2 | 2 | inventar |
| [rtc_settings.dart](lib/ui/components/rtc_settings.dart) | RtcSettings | 8 | 13 | inventar |
| [security_monitor.dart](lib/ui/components/security_monitor.dart) | SecurityProfiles, _Monitor, _Detail, _Pulse, _Radar | 10 | 15 | direct |
| [session_key_badge.dart](lib/ui/components/session_key_badge.dart) | SessionKeyBadge, _SecurityCapsule | 0 | 0 | inventar |
| [share_sheet.dart](lib/ui/components/share_sheet.dart) | ShareSheet | 2 | 6 | inventar |
| [signal_call_paths.dart](lib/ui/components/signal_call_paths.dart) | suport | 0 | 0 | inventar |
| [signal_composer_paths.dart](lib/ui/components/signal_composer_paths.dart) | suport | 0 | 0 | inventar |
| [signal_receipt_paths.dart](lib/ui/components/signal_receipt_paths.dart) | suport | 0 | 0 | inventar |
| [vault_preview.dart](lib/ui/components/vault_preview.dart) | VaultPreview | 5 | 4 | direct |
| [video_preview.dart](lib/ui/components/video_preview.dart) | VideoPreview, VideoOverlayLabel | 0 | 0 | inventar |
| [design_tokens.dart](lib/ui/design_tokens.dart) | suport | 0 | 0 | direct |
| [lucide_icons.dart](lib/ui/lucide_icons.dart) | Lucide, LucidePainter | 0 | 0 | inventar |
| [qr_code_encoder.dart](lib/ui/qr_code_encoder.dart) | QrView, _QrPainter | 0 | 0 | inventar |
| [shared_widgets.dart](lib/ui/shared_widgets.dart) | Pressable, RSpin, RPage, RBlock, RInline, RHdr, RHdrTitle, RIconBtn, RMenuAction, RSelectionMark, RBtn, RChip, RDot, RBadge, RSection, _RowScope, RRows, SettingsStyle, RCard, RRow, REntry, RIconFrame, RLabel, RHint, RVal, RMono, RPad, RSwatches, RSwatch, RSwitch, RField, RListRow, RListName, RListPrev, RListMeta, RTabBar, RSheet, REnter, RActionHeader, RSheetTitle, RSheetText, RSheetActions, RToast, RCenter, RCenterText, REmpty, RDevWarnRow, RTypingDots | 16 | 15 | direct |
| [theme.dart](lib/ui/theme.dart) | suport | 0 | 0 | inventar |
| [ui_request_state.dart](lib/ui/ui_request_state.dart) | suport | 0 | 0 | inventar |
| [calls_view.dart](lib/ui/views/calls_view.dart) | CallsView | 5 | 4 | inventar |
| [chat_list_view.dart](lib/ui/views/chat_list_view.dart) | ChatsView | 14 | 14 | direct |
| [contact_profile_view.dart](lib/ui/views/contact_profile_view.dart) | _Up, _Sec, SessionProtectionCard, ContactView | 7 | 10 | inventar |
| [conversation_view.dart](lib/ui/views/conversation_view.dart) | ChatView, _VideoThumb | 41 | 36 | inventar |
| [find_friend_view.dart](lib/ui/views/find_friend_view.dart) | FindFriendView | 9 | 8 | direct |
| [message_actions.dart](lib/ui/views/message_actions.dart) | suport | 19 | 24 | direct |
| [nearby_people_view.dart](lib/ui/views/nearby_people_view.dart) | _Up, _Gap, _LinkChip, PeopleView | 5 | 9 | direct |
| [onboarding_view.dart](lib/ui/views/onboarding_view.dart) | OnboardingView | 8 | 4 | inventar |
| [permissions_gate_view.dart](lib/ui/views/permissions_gate_view.dart) | GateView | 3 | 7 | inventar |
| [settings_view.dart](lib/ui/views/settings_view.dart) | SettingsView, _Select, _LoraRadios | 42 | 86 | direct |
| [app_shell.dart](lib/app_shell.dart) | RipploApp, _TabSwipe, _Guard, _Shell | 2 | 1 | inventar |
| [navigation_stack.dart](lib/navigation_stack.dart) | suport | 0 | 0 | inventar |
