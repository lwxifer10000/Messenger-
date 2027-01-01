// Source: simplex-chat v7.1.7 Operators/Presets.hs and simplexmq
// 30d3edf0e272c2da0af64f83dce9b7d53a5f1eb2 FileTransfer/Client/Presets.hs.
// The SDK still owns certificates, enabled servers and operator consent.
// Include old queue destinations without ever enabling them for new queues.
typedef OperatorRoute = ({String host, String onion, String pin, bool file});

const publicOperatorRoutes = <OperatorRoute>[
  (host: 'smp8.simplex.im', onion: 'beccx4yfxxbvyhqypaavemqurytl6hozr47wfc7uuecacjqdvwpw2xid.onion',
    pin: '0YuTwO05YJWS8rkjn9eLJDjQhFKvIYd8d4xG8X1blIU=', file: false),
  (host: 'smp9.simplex.im', onion: 'jssqzccmrcws6bhmn77vgmhfjmhwlyr3u7puw4erkyoosywgl67slqqd.onion',
    pin: 'SkIkI6EPd2D63F4xFKfHk7I1UGZVNn6k1QWZ5rcyr6w=', file: false),
  (host: 'smp10.simplex.im', onion: 'rb2pbttocvnbrngnwziclp2f4ckjq65kebafws6g4hy22cdaiv5dwjqd.onion',
    pin: '6iIcWT_dF2zN_w5xzZEY7HI2Prbh3ldP07YTyDexPjE=', file: false),
  (host: 'smp11.simplex.im', onion: '6ioorbm6i3yxmuoezrhjk6f6qgkc4syabh7m3so74xunb5nzr4pwgfqd.onion',
    pin: '1OwYGt-yqOfe2IyVHhxz3ohqo3aCCMjtB-8wn4X_aoY=', file: false),
  (host: 'smp12.simplex.im', onion: 'ie42b5weq7zdkghocs3mgxdjeuycheeqqmksntj57rmejagmg4eor5yd.onion',
    pin: 'UkMFNAXLXeAAe0beCa4w6X_zp18PwxSaSjY17BKUGXQ=', file: false),
  (host: 'smp14.simplex.im', onion: 'aspkyu2sopsnizbyfabtsicikr2s4r3ti35jogbcekhm3fsoeyjvgrid.onion',
    pin: 'enEkec4hlR3UtKx2NMpOUK_K4ZuDxjWBO1d9Y4YXVaA=', file: false),
  (host: 'smp15.simplex.im', onion: 'oauu4bgijybyhczbnxtlggo6hiubahmeutaqineuyy23aojpih3dajad.onion',
    pin: 'h--vW7ZSkXPeOUpfxlFGgauQmXNFOzGoizak7Ult7cw=', file: false),
  (host: 'smp16.simplex.im', onion: 'p3ktngodzi6qrf7w64mmde3syuzrv57y55hxabqcq3l5p6oi7yzze6qd.onion',
    pin: 'hejn2gVIqNU6xjtGM3OwQeuk8ZEbDXVJXAlnSBJBWUA=', file: false),
  (host: 'smp17.simplex.im', onion: 'ogtwfxyi3h2h5weftjjpjmxclhb5ugufa5rcyrmg7j4xlch7qsr5nuqd.onion',
    pin: 'ZKe4uxF4Z_aLJJOEsC-Y6hSkXgQS5-oc442JQGkyP8M=', file: false),
  (host: 'smp18.simplex.im', onion: 'lyqpnwbs2zqfr45jqkncwpywpbtq7jrhxnib5qddtr6npjyezuwd3nqd.onion',
    pin: 'PtsqghzQKU83kYTlQ1VKg996dW4Cw4x_bvpKmiv8uns=', file: false),
  (host: 'smp19.simplex.im', onion: 'i53bbtoqhlc365k6kxzwdp5w3cdt433s7bwh3y32rcbml2vztiyyz5id.onion',
    pin: 'N_McQS3F9TGoh4ER0QstUf55kGnNSd-wXfNPZ7HukcM=', file: false),
  (host: 'smp4.simplex.im', onion: 'o5vmywmrnaxalvz6wi3zicyftgio6psuvyniis6gco6bp6ekl4cqj4id.onion',
    pin: 'u2dS9sG8nMNURyZwqASV4yROM28Er0luVTx5X1CsMrU=', file: false),
  (host: 'smp5.simplex.im', onion: 'jjbyvoemxysm7qxap7m5d5m35jzv5qq6gnlv7s4rsn7tdwwmuqciwpid.onion',
    pin: 'hpq7_4gGJiilmz5Rf-CswuU5kZGkm_zOIooSw6yALRg=', file: false),
  (host: 'smp6.simplex.im', onion: 'bylepyau3ty4czmn77q4fglvperknl4bi2eb2fdy2bh4jxtf32kf73yd.onion',
    pin: 'PQUV2eL0t7OStZOoAsPEV2QYWt4-xilbakvGUGOItUo=', file: false),
  (host: 'smp1.simplexonflux.com', onion: 'qb4yoanyl4p7o33yrknv4rs6qo7ugeb2tu2zo66sbebezs4cpyosarid.onion',
    pin: 'xQW_ufMkGE20UrTlBl8QqceG1tbuylXhr9VOLPyRJmw=', file: false),
  (host: 'smp2.simplexonflux.com', onion: 'yiqtuh3q4x7hgovkomafsod52wvfjucdljqbbipg5sdssnklgongxbqd.onion',
    pin: 'LDnWZVlAUInmjmdpQQoIo6FUinRXGe0q3zi5okXDE4s=', file: false),
  (host: 'smp3.simplexonflux.com', onion: 'a5lm4k7ufei66cdck6fy63r4lmkqy3dekmmb7jkfdm5ivi6kfaojshad.onion',
    pin: '1jne379u7IDJSxAvXbWb_JgoE7iabcslX0LBF22Rej0=', file: false),
  (host: 'smp4.simplexonflux.com', onion: 'qpcz2axyy66u26hfdd2e23uohcf3y6c36mn7dcuilcgnwjasnrvnxjqd.onion',
    pin: 'xmAmqj75I9mWrUihLUlI0ZuNLXlIwFIlHRq5Pb6cHAU=', file: false),
  (host: 'smp5.simplexonflux.com', onion: '4ao347qwiuluyd45xunmii4skjigzuuox53hpdsgbwxqafd4yrticead.onion',
    pin: 'rWvBYyTamuRCBYb_KAn-nsejg879ndhiTg5Sq3k0xWA=', file: false),
  (host: 'smp6.simplexonflux.com', onion: 'hury6ot3ymebbr2535mlp7gcxzrjpc6oujhtfxcfh2m4fal4xw5fq6qd.onion',
    pin: 'PN7-uqLBToqlf1NxHEaiL35lV2vBpXq8Nj8BW11bU48=', file: false),
  (host: 'xftp1.simplexonflux.com', onion: 'apl3pumq3emwqtrztykyyoomdx4dg6ysql5zek2bi3rgznz7ai3odkid.onion',
    pin: '92Sctlc09vHl_nAqF2min88zKyjdYJ9mgxRCJns5K2U=', file: true),
  (host: 'xftp2.simplexonflux.com', onion: 'c5jjecisncnngysah3cz2mppediutfelco4asx65mi75d44njvua3xid.onion',
    pin: 'YBXy4f5zU1CEhnbbCzVWTNVNsaETcAGmYqGNxHntiE8=', file: true),
  (host: 'xftp3.simplexonflux.com', onion: 'dc4mohiubvbnsdfqqn7xhlhpqs5u4tjzp7xpz6v6corwvzvqjtaqqiqd.onion',
    pin: 'ARQO74ZSvv2OrulRF3CdgwPz_AMy27r0phtLSq5b664=', file: true),
  (host: 'xftp4.simplexonflux.com', onion: '4qq5pzier3i4yhpuhcrhfbl6j25udc4czoyascrj4yswhodhfwev3nyd.onion',
    pin: 'ub2jmAa9U0uQCy90O-fSUNaYCj6sdhl49Jh3VpNXP58=', file: true),
  (host: 'xftp5.simplexonflux.com', onion: 'q7itltdn32hjmgcqwhow4tay5ijetng3ur32bolssw32fvc5jrwvozad.onion',
    pin: 'Rh19D5e4Eez37DEE9hAlXDB3gZa1BdFYJTPgJWPO9OI=', file: true),
  (host: 'xftp6.simplexonflux.com', onion: 'upvzf23ou6nrmaf3qgnhd6cn3d74tvivlmz3p7wdfwq6fhthjrjiiqid.onion',
    pin: '0AznwoyfX8Od9T_acp1QeeKtxUi676IBIiQjXVwbdyU=', file: true),
  (host: 'xftp1.simplex.im', onion: 'blisztokwh6alt5oem45f2eksm2xdowxszmhjesntcyolmhutoon7sid.onion',
    pin: 'da1aH3nOT-9G8lV7bWamhxpDYdJ1xmW7j3JpGaDR5Ug=', file: true),
  (host: 'xftp2.simplex.im', onion: 'jk6jybnel5hin2am5omd7g3hyvb4tfkyl7ea4vx5ldi7gpvz5ogqtcqd.onion',
    pin: '5vog2Imy1ExJB_7zDZrkV1KDWi96jYFyy9CL6fndBVw=', file: true),
  (host: 'xftp3.simplex.im', onion: 'pqhchr4bpkzef5wra4hnmzvppn5j5mjrpzkh5ixx6mhylnxxd6lmwnad.onion',
    pin: 'PYa32DdYNFWi0uZZOprWQoQpIk5qyjRJ3EF7bVpbsn8=', file: true),
  (host: 'xftp4.simplex.im', onion: 'q2lrjgiyo2efyweksavwxh3dlsrxetaxjztde2x5nateugrtrwzvmdid.onion',
    pin: 'k_GgQl40UZVV0Y4BX9ZTyMVqX5ZewcLW0waQIl7AYDE=', file: true),
  (host: 'xftp5.simplex.im', onion: '2kikdbdhlrluburwt6q6rnoxvezcm2ifx2hj463jlunkeftlzm7hf3qd.onion',
    pin: '-bIo6o8wuVc4wpZkZD3tH-rCeYaeER_0lz1ffQcSJDs=', file: true),
  (host: 'xftp6.simplex.im', onion: 'tg3fmu6houq7vfqlsipm2qqzhtpgxesnuydqozx3khojxydhs53sbbyd.onion',
    pin: '6nSvtY9pJn6PXWTAIMNl95E1Kk1vD7FM2TeOA64CFLg=', file: true),
];

/// A native bridge may only resolve a published alias to its exact private
/// service. No suffix match, system DNS, direct IP or arbitrary port.
OperatorRoute? operatorDestination(String host, int port) {
  for (final route in publicOperatorRoutes) {
    if (host != route.onion && host != route.host) continue;
    if (port == 443 || (!route.file && port == 5223)) return route;
  }
  return null;
}
