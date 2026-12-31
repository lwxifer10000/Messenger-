import 'package:flutter_test/flutter_test.dart';
import 'package:ripplo/contributor_logins.dart';
import 'package:ripplo/translations.dart';

final _plural = RegExp(r'_(zero|one|two|few|many|other)$');
final _ph = RegExp(r'\{(\w+)\}');

String _base(String k) => k.replaceFirst(_plural, '');

void main() {
  final en = i18nTable('en');
  final ro = i18nTable('ro');

  test('key sets match apart from plural categories', () {
    const newKeys = {
      'callAverage',
      'callPeakLoss',
      'callPeakVideo',
      'callInterruptions',
      'callGroupAudioPeers',
      'callGroupVideoPeers',
      'callGroupDrops',
      'callPeerLost',
      'callTimeoutLost',
      'callTransportLost',
      'callSetupLost',
      'callInviteLost',
      'callMediaStalled',
      'callIceInterrupted',
      'callOnionInterrupted',
      'callCameraInterrupted',
      'callTorVideoLost',
      'callVoiceJitter',
      'callVoiceRecovery',
      'callVideoDevice',
      'callTorVideoRetry',
      'callTorVideoRetrying',
      'xftpDraftBusy',
      'xftpRequestText',
      'xftpDamaged',
      'xftpDetached',
      'xftpRequestResend',
      'xftpSpace',
      'xftpParts',
      'xftpAuto231',
      'xftpAutoHint231',
      'xftpReselect',
      'xftpResumeHint',
      'xftpVerifying',
      'xftpWrongSource',
      'xftpIncomplete',
      'xftpStillPending',
      'xftpShowParts',
      'xftpHideParts',
      'xftpWaitingParts',
      'xftpDownloadAll',
      'xftpPartsHint',
      'xftpQueue',
      'xftpPaused',
      'xftpPause',
      'xftpResume',
      'xftpStop',
      'xftpCombine',
      'xftpNeedParts',
      'artSceneHoney',
      'artSceneFan',
      'artScenePearl',
      'artSceneGlass',
      'artSceneBamboo',
      'artSceneEclipse',
      'artSceneWeave',
      'artSceneLotus',
      'artSceneMesa',
      'artSceneAtlasLines',
      'artSceneKeys',
      'artSceneMosaic',
      'artSceneLanterns',
      'artSceneRainpool',
      'artSceneButterfly',
      'artSceneSnowfall',
      'artSceneHarbor',
      'artSceneReed',
      'artSceneBubbles',
      'artSceneMoonphase',
      'artSceneSatin',
      'artSceneDandelion',
      'artSceneJellies',
      'artSceneFirework',
      'artSceneHelix',
      'artSceneSpectrum',
      'artSceneKoi',
      'artSceneVortex',
      'artSceneSkyline',
      'artScenePrism',
      'artSceneClockwork',
      'artSceneElectric',
      'artSceneComets',
      'artSceneBloom',
      'artSceneWaves',
      'artSceneBalloon',
      'artSceneBinary',
      'artSceneDisco',
      'queued213',
      'file213',
      'paused213',
      'upload213',
      'receipt213',
      'smpCapacity229',
      'smpProofWait229',
      'lateProof230',
      'updatePending230',
      'updatePrompt230',
      'updateSpace230',
      'test213',
      'wake213',
      'pending213',
      'proof214',
      'checkpoint214',
      'stale214',
      'absent214',
      'signal214',
      'pair212',
      'join212',
      'quota212',
      'trust212',
      'trustHelp212',
      'pairHelp212',
      'remote212',
      'checkBackup212',
      'backupReport229',
      'backupPartial229',
      'backupExternal229',
      'backupFind229',
      'backupMany231',
      'backupLimit231',
      'backupManyHint231',
      'backupFound231',
      'backupConfirm231',
      'backupAdded231',
      'backupChanged231',
      'backupOne229',
      'backupOneHint229',
      'backupAbsent229',
      'backupFound229',
      'backupAdded229',
      'missingFiles229',
      'missingFilesHint229',
      'verified212',
      'blockedAlert211',
      'loss210',
      'directCallShort',
      'directCallTitle',
      'directCallWarning',
      'directCallTor',
      'directCallAllow',
      'directCallExplain',
      'monitorDirectCall',
      'torResumeProfile',
      'torPending',
      'sourceCodeLink',
      'simplexRules',
      'operatorConfirm',
      'simplexRenew',
      'encryptedRelay',
      'relayReceipt',
      'relayPaired',
      'relayInfo',
      'peerHelp',
      'peerLocal',
      'peerWaiting',

      'routeReset',
      'routeEngine',
      'pqUnconfirmed',
      'diagCopied',
      'diagError',
      'diag_disabled',
      'diag_policy',
      'diag_offline',
      'diag_radio',
      'diag_tor',
      'diag_failed',
      'diag_degraded',
      'diag_unavailable',
      'diag_partial',
      'diag_checking',
      'diag_checked',
      'routeChecked',
      'routeQueue',
      'routeAttempt',
      'routeFailover',
      'routeReceipt',
      'routeEligible',
      'routeUnavailable',
      'transportOff',
      'transportPause',
      'transportNeedsSimplex',
      'onionOff',
      'mobileCount_one',
      'automaticWaiting',
      'atlasAreaHint',
      'atlasZone',
      'atlasRefresh',
      'atlasFull',
      'atlasAreaChoose',
      'atlasShow',
      'atlasDeleted',
      'atlasSaved',
      'atlasLocalOnly',
      'atlasProblem',
      'atlasDetails',
      'atlasDownload',
      'atlasRemove',
      'atlasConsent',
      'bk_reverted',
      'bk_restart',
      'openMapApp',
      'chooseMapPin',
      'pinnedPoint',
      'fileLimit',
      'nearPin',
      'livePeople',
      'liveActive',
      'liveStop',
      'liveUnavailable',
      'liveEmpty',
      'liveLocal',
      'liveFix',
      'emojiRude',
      'emojiRomania',
      'setCommunication',
      'alertMenuHint',
      'videoCall',
      'audioCall',
      'posterFailed',
      'viewPhoto',
      'groupPhotoFailed',
      'groupPicture',
      'log_groupPhoto',
      'castCinema',
      'castSeries',
      'castAnime',
      'castGames',
      'castToons',
      'displayTheme',
      'scanContactHint',
      'artStill',
      'artAnimated',
      'artUltra',
      'artLinen',
      'artJade',
      'artDune',
      'artIndigo',
      'artNoir',
      'artForest',
      'artCloud',
      'artSunset',
      'artArcade',
      'artOrbit',
      'artWarp',
      'artCinema',
      'artSky',
      'artNeon',
      'artSakura',
      'artMoon',
      'artLove',
      'artCandy',
      'artOcean',
      'artPop',
      'artCarbon',
      'artSlate',

      'incomingVideoCall',
      'newCall',
      'backupPreparing',
      'backupStatusTimeout',
      'bk_window_protection',
      'contactFallbacks',
      'contactFallbackIssue',
      'trCheckShort',
      'trBothShort',
      'trWaitingShort',
      'backupIdentity',
      'dismissSheet',
      'monitorTitle',
      'monitorChecks',
      'monitorFailed',
      'monitorIdentity',
      'monitorProfile',
      'monitor_performance',
      'monitor_balanced',
      'monitor_maximum',
      'torLabel',
      'onionHint',
      'bridgeLabel',
      'monitorReadyOnion',
      'bridgeHint',
      'snowConsent',
      'webHint',
      'badBridge',
      'torConsent',
      'torHint',
      'torDisabled',
      'torWaiting',
      'torReady',
      'routeDown',
      'routeWaiting',
      'monitorApply',
      'monitorResume',
      'monitorPaused',
      'monitorLocked',
      'monitorWarnings',
      'monitorGood',
      'monitorWait',
      'monitorLocal',
      'monitorStorage',
      'monitorSignal',
      'monitorTransport',
      'monitorRadio',
      'monitorNearby',
      'monitorSmp',
      'monitorPrivacy',
      'monitorOn',
      'monitorOff',

      'log_transfer',
      'confirm_transfer',
      'offerOwner',
      'offerHint',
      'acceptOwner',
      'rejectOwner',
      'cancelOwner',
      'transferWait',
      'recoverOwner',
      'recoverHint',
      'checkOwner',

      'log_add',
      'log_remove',
      'log_ban',
      'log_unban',
      'log_staffInvite',
      'staffInvite',
      'memberBans',
      'memberSync',
      'memberExited',
      'groupFullUltra',
      'noEligibleUltra',
      'memberPrivacy',
      'confirm_add',
      'confirm_remove',
      'confirm_ban',
      'confirm_unban',
      'role_member',
      'role_visitor',
      'modVisitor',
      'modRead',
      'modExpires',
      'modMute',
      'modLift',
      'modApply',
      'modManage',
      'modRole',
      'modEdit',
      'modEdited',
      'modHide',
      'modHidden',
      'modConfirm',
      'modRequested',
      'modReview',
      'modFailed',
      'modPosting',
      'post_all',
      'post_staff',
      'post_admin',
      'modLog',
      'log_role',
      'log_mute',
      'log_posting',
      'log_edit',
      'log_hide',
      'mute_5',
      'mute_30',
      'mute_60',
      'mute_1440',
      'mute_10080',
      'mute_43200',
      'gcAdmission',
      'gcAllow',
      'gcLocal',
      'gcNetInfo',
      'gcNetInvite',
      'gcNetConnecting',
      'gcRestoring',
      'gcAdd',
      'gcConfirm',
      'gcRemove',
      'gcVoice',
      'gcVideo',
      'gcInfo',
      'gcAll',
      'gcStart',
      'gcUnavailable',
      'gcDisconnected',
      'gcCameraError',
      'gcInvitation',
      'gcConnecting',
      'gcWaiting',
      'gcJoin',
      'gcLeave',

      'callsTab',
      'contactsTab',
      'callsAll',
      'callsMissed',
      'callsAudio',
      'callsIn',
      'callsOut',
      'olderCalls',
      'callNoMatch',
      'callsEmpty',
      'callsRetry',
      'callsError',
      'callsRedial',

      'recoveryWindowFailed',
      'guardExternal',
      'guardApp',
      'guardActive',
      'guardIncomplete',
      'guardQuarantine',
      'guardCheck',
      'guardHttp',
      'guardIdn',
      'guardHost',
      'guardHidden',
      'guardRedirect',
      'guardExecutable',
      'guardDownload',
      'identityConfirmed',
      'pqSinglePending',
      'pqGroupPending',
      'setPersonal',
      'setConnection',
      'setSystem',
      'setPrivacyHint',
      'setChats',
      'setChatsHint',
      'setLookHint',
      'setNetworkHint',
      'setRadio',
      'setRadioHint',
      'setBackup',
      'setBackupHint',
      'setAbout',
      'setNew',
      'setProfile',
      'setLocal',
      'setCalls',
      'setDevice',
      'setAlerts',
      'setDetails',
      'setDevHint',
      'setEditHint',

      'bk_as',
      'bk_writing',
      'bk_checking',
      'bk_permission',
      'bk_space',
      'bk_incomplete',
      'bk_storage',
      'bk_invalid_source',
      'diagDelivery',
      'diagQueues',
      'diagCopyDelivery',
      'privateSubmission',
      'diagPrivate',
      'diagBackground',
      'diagAlertsOff',
      'diagUnavailable',
      'mobileOffError',
      'buzzWait',
      'buzzHint',
      'autoAttachments',
      'autoAttachmentsHint',
      'mapMe',
      'mapLocal',
      'mapFitAll',
      'mapDirect',
      'mapNear',
      'mapRoute',
      'mapRoad',
      'mapConsent',
      'mapChanged',
      'mapFailed',
      'routeRight',
      'routeSlightRight',
      'routeSlightLeft',
      'routeLeft',
      'routeStraight',
      'routeArrive',
      'routeRound',
      'routeBack',
      'routeStart',
      'openContactsMap',
      'chatLive',
      'chatLiveConsent',
      'chatLivePin',
      'chatLiveStart',
      'chatLiveStop',
      'chatLiveTools',
      'chatLiveUnlimited',
      'chatLiveWait',
      'chatLiveWaiting',
      'chatLiveUnconfirmed',
      'rtcEnableDirect',
      'rtcLocked',
      'rtcOffline',
      'smpDisabledHint',
      'smpExcludedHint',
      'smpTorWait',
      'smpPrivateHint',
      'smpLostHint',
      'd209Confirmed',
      'd209Unknown',
      'd209Waiting',
      'd209Silent',
      'd209Suspended',
      'd209Blocked',
      'd209Cooldown',
      'd209Changed',
      'd209Verify',
      'd209Mobile',
      'd209Queue',
      'd209P2P',
      'd209Reserve',
      'd209NoReserve',
      'd209Restricted',
      'd209Saver',
      'd209Idle',
      'd209Help',
      'd209Running',
      'd209Repair',
      'smpBlocked208', 'smpBridge208', 'smpTerms208', 'smpQrBoth', 'smpQrLocal',
      'smpQrEnable', 'smpQrFailed', 'smpTorStandard', 'smpJoining208', 'smpUnknown208',
      'rtcPairing',
      'rtcInvite',
      'torReadWarning',
      'dialing198',
      'remoteReceived198',
      'remoteRinging198',
      'noReceipt198',
      'noAlert198',
      'directAllowed198',
    };
    // The title Moderator has the same spelling in both languages.
    expect(en['role_moderator'], 'Moderator');
    expect(ro['role_moderator'], 'Moderator');
    expect(en.length, 971 + newKeys.length);
    expect(ro.length, 973 + newKeys.length);
    for (final k in newKeys) {
      expect(en[k], isNotEmpty, reason: k);
      expect(ro[k], isNotEmpty, reason: k);
      if (k != 'setPersonal' && k != 'artSceneLotus') {
        expect(ro[k], isNot(en[k]), reason: k);
      }
    }
    expect(ro['newerMessages'], 'Arată mesajele mai noi');
    expect(ro['latestMessages'], 'Mergi la ultimele mesaje');
    expect(ro['historyFailed'], 'Nu am putut încărca mesajele');
    expect(en['newerMessages'], 'Show newer messages');
    expect(en['latestMessages'], 'Jump to latest');
    expect(en['historyFailed'], 'Could not load messages');
    expect(en['pqGroup'], contains('each other member'));
    expect(en['pqGroup'], contains('cannot verify sessions'));
    expect(ro['pqGroup'], contains('fiecare dintre ceilalți membri'));
    expect(ro['pqGroup'], contains('nu poate verifica sesiunile'));
    expect(en['outReaction'], 'Reaction');
    expect(ro['outReaction'], 'Reacție');
    expect(en['btNorth'], contains('magnetic north'));
    expect(ro['btNorth'], contains('nordul magnetic'));
    expect(en['btEstimate'], 'Estimated via Bluetooth');
    expect(ro['btEstimate'], 'Estimare prin Bluetooth');
    expect(en['voiceInterrupted'], contains('Voice message discarded'));
    expect(ro['voiceInterrupted'], contains('Mesajul vocal a fost anulat'));
    expect(ro['callUploadLimited'], 'Trimitere lentă');
    expect(ro['callVideoBluetooth'], contains('Bluetooth'));
    expect(ro['callVideoChecking'], contains('anula'));
    expect(ro['callVideoWeakWifi'], contains('Apelul audio continuă'));
    for (final table in [ro, en]) {
      expect(
        table.keys.where(
          RegExp(
            r'^(sms|mms|sim[A-Z]|callChooseSim|sharePerson|status_sms)',
          ).hasMatch,
        ),
        isEmpty,
      );
      for (final removed in const [
        'rtcTitle', 'rtcRepair', 'rtcPairNow', 'rtcShare', 'rtcPaste', 'rtcPrivateHelp',
      ]) {
        expect(table.containsKey(removed), isFalse, reason: removed);
      }
      expect(table['rtcIntro'], contains('WebRTC'));
      expect(table['callHdOnly'], contains('720p'));
      expect(table['callHdOnly'], contains('60 FPS'));
      expect(table.keys, isNot(contains('callUseEconomy')));
      expect(table.keys, isNot(contains('callAuto')));
      expect(table['netCallsHint'], isNot(contains('4K')));
    }
    expect(en['callCancelCheck'], 'Cancel video check');
    expect(en['documentConfirming'], 'Checking storage');
    expect(ro['documentConfirming'], 'Se verifică salvarea');
    expect(en['newMessage'], 'New message');
    expect(ro['newMessage'], 'Mesaj nou');
    final enBase = en.keys.map(_base).toSet();
    final roBase = ro.keys.map(_base).toSet();
    expect(roBase, enBase);
    expect(
      en.keys.where((k) => !_plural.hasMatch(k)).toSet(),
      ro.keys.where((k) => !_plural.hasMatch(k)).toSet(),
    );
  });

  test('video timeout and retry are localized', () {
    expect(en['videoTimeout'], 'The video player stopped responding.');
    expect(ro['videoTimeout'], 'Playerul video nu mai răspunde.');
    expect(en['retry'], 'Retry');
    expect(ro['retry'], 'Reîncearcă');
    expect(en['videoRetryAt'], 'Retry from {time}');
    expect(ro['videoRetryAt'], 'Reîncearcă de la {time}');
    expect(en['videoFromStart'], 'Play from the start');
    expect(ro['videoFromStart'], 'Redă de la început');
  });

  test('only intentionally empty labels are blank', () {
    expect(en.entries.where((e) => e.value.isEmpty).map((e) => e.key).toSet(), {
      'method_none',
      'status_received',
    });
    expect(ro.entries.where((e) => e.value.isEmpty).map((e) => e.key).toSet(), {
      'method_none',
      'status_received',
    });
  });

  test('every EN placeholder appears in RO', () {
    for (final e in en.entries) {
      final pk = ro.containsKey(e.key) ? e.key : null;
      if (pk == null) continue;
      final enPh = _ph.allMatches(e.value).map((m) => m[1]).toSet();
      final roPh = _ph.allMatches(ro[pk]!).map((m) => m[1]).toSet();
      expect(roPh.containsAll(enPh), isTrue, reason: e.key);
    }
  });

  test('t interpolates, falls back and pluralises', () {
    setLocale('en');
    expect(t('nope_key'), 'nope_key');
    expect(t('undecryptable', {'name': 'Ann'}), contains('Ann'));
    expect(t('undecryptable'), isNot(contains('{')));
    expect(t('hops', {'n': 1}), en['hops_one']!.replaceAll('{n}', '1'));
    expect(t('hops', {'n': 3}), en['hops_other']!.replaceAll('{n}', '3'));
    setLocale('ro');
    expect(pluralCategory('ro', 1), 'one');
    for (final n in [0, 1.5, 2, 12, 19, 101, 119]) {
      expect(pluralCategory('ro', n), 'few');
    }
    for (final n in [20, 22, 100, 120]) {
      expect(pluralCategory('ro', n), 'other');
    }
    expect(t('viaPhones', {'n': 20}), 'Livrat prin 20 de telefoane');
    expect(i18nTable('pl'), isEmpty);
    expect(t('hops', {'n': 3}), ro['hops_few']!.replaceAll('{n}', '3'));
    expect(t('chats'), ro['chats']);
    setLocale('en');
  });

  test('contributors', () {
    expect(contributors, [
      {'login': 'Nahida4479'},
    ]);
  });
}
