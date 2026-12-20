import { useEffect, useLayoutEffect, useRef, useState } from 'react';
import AppPreview from './components/AppPreview.jsx';
import AboutTerminal from './components/AboutTerminal.jsx';
import CipherText from './components/CipherText.jsx';
import StackMatrix from './components/StackMatrix.jsx';
import DropleWordmark from './components/DropleWordmark.jsx';
import {
  DEFAULT_LANG,
  LANGUAGES,
  LANG_STORAGE_KEY,
  TRANSLATIONS,
} from './i18n.js';

const FALLBACK_VERSION = '1.8.9';
const RELEASE_API_URL = 'https://api.github.com/repos/VirzaPixel/Drople/releases/latest';
const RELEASE_CACHE_KEY = 'drople.latestRelease.v1';
const RELEASE_CACHE_TTL = 10 * 60 * 1000;
const SCRAMBLE_CHARS = '!<>-_\\/[]{}()=+*^?#@%&0123456789';

const NAV_ITEMS = [
  { id: 'home', href: '#home' },
  { id: 'preview', href: '#preview' },
  { id: 'installation', href: '#installation' },
  { id: 'about', href: '#about' },
];

const PLATFORMS = {
  android: {
    id: 'android',
    tabLabel: 'Android',
    ext: '.apk',
  },
  linux: {
    id: 'linux',
    tabLabel: 'Linux',
    ext: '.deb',
  },
  windows: {
    id: 'windows',
    tabLabel: 'Windows',
    ext: '.exe',
  },
};

const ASCII_WINDOWS = String.raw`               -------++*++**########***************++++==-==--=----------=---=-------------
           ----=--------=====--===-=====+=+++++++++++===++=+============+==-=-------------------
         ---=------------------------=-=-===+++++++++++===+=====+=======--=--------::::::---=-=--
        -==----:::::--:--------------=====++=++++++++++====+++++++=======-=-------::-:::.:::: :--:.
     .-+=---:.::::-:-:-::::---------=======+=++++++++++++====+===+=======---=--------:-..::::-:-:.-=:
    :-=----:::::::::.:::::::------=-======++=+++++++++++=+=++++=+========-=--------:-:-:....:...::-::.
   -==--:::......:.:::::-:--------=-======+==+++++++++++++++=++++========------------:-:::.:::..:.:::-.
  -==--:::...:::..::::-:--:---------======+==+++++++++++++=++=+==+==+==-==--------:--::::..::::::..::.:.
 -----::.:.:::::..::::::-::-:--------=======+++=+++++++++++++++=++===-===--=--------:-:::..::::::..:::. --
------.-:..:::::.:::::::------------=======+====+++++++++++++++==+======------------:::-::..::::::.::---=:-
-=----:-::..::::..::.:::-::------=-========+=++=++++++++++++++==+=========-------------:::::......::::-----
-=----::..:.::::..::::--:--------=-=========+===+++++=++++++++=+=====-==++##%%%%#%#*==-:-:::::::.::-::-:---
-=-----::::..:...:::::-:-:---------==========++=++====++++++*%@@@@@@@@@@#-           ---::-:::::::::-:-----
-=----::-:::...:::::::-:--------=-=-=-============+%@@@@@@@@%=:                      *--:-:::.::.::-:------
-==---:-::::.-.::.-:-:-:---------=+*%@@@@@@@@@@#++#+                                 +--:.--:-:-::-:-------
-===----:.:::.::--:::-=+*##@%@@@@#%--          #+=%.                                 +---..:. .:.:-------=-
-==----:::-::::::::--=:                        @==@:                                 +=---::-:-:.------=-=-
-+=------::::::::::--+                         @+=@:                                 #=---::--:---------==-
-====---::::::-::--:-*                         @==%:                                 *=--=--------------==-
-==-----::-::::::-:--*                         @=+%:                                 *=---------------=-==-
-===-=----:-::--::---*                         @=-#:                                 #-+:----:-----=+-====-
-===-------:-::-:----*                         @==#:                                 #--==-=--+-----=-=-==-
-====--------:-------#                         @==#:                                 #=-==-=----++=-=-=-==-
-====-----::-:--:----#                         @=-#:                                 @+==--=-==-===-=-====-
-====-=------::-----=#                         @=-#:                                 %========-====-==-===-
-=====---------------#                         @=-#:                                 @+=========----+-====-
-======--------------#                         @=-#:                                 #=====------*--+-====-
-====-=------:-------*                         #=-*.                                 #=----==+-=--==+-====-
-======--------------+#%@@@@@@@@@@@@@@@@@@@@@@%*--+#@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@%#==-==-======-===-===-
-=======-=-----------+%@@@@@@@@@@@@@@@@@@@@@@@%*==+#@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@*==+===-=====-=-=====-
-=======------------=#                         %-=*.                                 #+=-=-===============-
-=======----------=-=%                         @=-#:                                 @+=============-==+==-
-==-======------=---+%                         @==#:                                 @+==========+========-
-=========--=-=----==%                         @==%:                                 @+=============+=====-
-=========--=---===-=@                         @==%:                                 @+=========+++-====+=-
-==========-=-==----=@                         @==%:                                 @+===+==++=+====+====-
-==========-=----====@                         @==%:                                 @++=+=-++=-=+=+====+=-
-=========-====-+-=-=@                         @=-#:                                 @*==-+++=+=+++-++====-
-===========+---=+--=@                         @==%:                                 @*-+++=======++=-++++-
-===============---==@                         @==%:                                 @*++==========+++=++=-
-====================@                         @==%:                                 @*=====++++=+===+=+==-
-====================#                         @==%:                                 @*+==++==============-
-==*========+======++#%@@@@@@@@@%+=.           %==#:                                 @++====++++++=+====+=-
-==-===++===+=++====-==+-+====+=**#%@@@@@@@@@@+#==#-                                 @+=+===+=====+=+===+=-
-=+=+=++=====+==========++===================++===+%@@@@@@@%+.                       @+==++=++++++=+=+++++-
-==+=+=+=+++==+===================-================-=======+#@@@@@@@@@@@%-.          #+=+=++==+++++=+====+-
-====+==========+====+========================+==+=+====+==++=======-==+*%@@@@@@@@@@%%++++++++++++++===+++-
--=+++++=+==++====+++++================+===========+==+==============+=======++===++++=++++++++++++++==+=+-
--=====+=====+=+=======++==================+=====+-====================+====+====+++==++++++++++++++++=++--
 --==++==++=++++==++====++=========================================+====+==++=+====+++=++=+++=+=+++=+=+=+-
  -=++-++=++++=++++==+===+=+==========================================+==++====+=++=+++++++=+=+=++=+=+=+-
   -=+=++=+=+++=++==+=+====++=++========+++++++==============++++++==+=++====+=++++++++===+++=++=+=++++=
    --+++=+=+++++=++=++=+=======++++++++=======+++++++++++++++=============++=+++++++++=++++++++++=++--
     --=+++=++++++==++==++++=============================================+==++=+++=====+++++++++++++--
       --++++++++++++=++===+=+==++++++++===++==+++++++++++++++++======+=++++=+++=+++=+++++++++++++--
        ----++++++++++++=+++============================================+==+=+++++=++++++++++++----
           ----+++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++++----
               ------+++***********************************************************++-------
                      ----------------------------------------------------------------`;

const ASCII_WINDOWS_LABEL = String.raw`   ++++       ++++       +++       =+++:                                      =+++++++
   ++++       ++++       +++       +++++                                         +++++
    ++++     ++++++     ++++        +++                                           ++++
    ++++     ++++++     ++++                                                      ++++
     ++++   ++++++++   ++++          ++         ++     :+=-             ++        ++++       ++     :+=-        ++++      ++++      +++        ++      ++
     ++++   ++++  ++++ ++++      ++++++     ++++++:++++++++++     ++++++:+++++++++++++  ++++++:++++++++++       ++++      ++++      +++   +++++++++++++++++++
     ++++   ++++  ++++ ++++        ++++       ++++.     -++++-      ++++.      -++++-     ++++.     -++++-       ++++    ++++++    +++      +++++
      ++++  ++++  ++++ ++++        ++++       ++++.      =+++=      ++++.       =+++=     ++++.      =+++=       ++++    ++++++    +++      +++++
      ++++++++++  ++++++++++       ++++       ++++.      -+++=      ++++.       -+++=     ++++.      -+++=        ++++  ++++++++  ++++      ++++++++
       ++++++++    ++++++++        ++++       ++++.      -+++=      ++++.       -+++=     ++++.      -+++=        ++++  ++++  ++++ ++++      ++++++++++++++
        ++++++      ++++++         ++++       ++++.      -+++=      ++++.       -+++=     ++++.      -+++=         ++++ ++++  ++++ ++++                +++++
        ++++++      ++++++         ++++       ++++.      -+++=      ++++.       -+++=     ++++.      -+++=         ++++++++   ++++++++                 +++++
         ++++        ++++          ++++       ++++.      -+++=      ++++.       -+++=     +++++-    -+++++-         ++++++     ++++++              ::  +++++
  =+++++++            +++++++=   =++++++--  =+++++++=  =++++++++  =+++++++=  =++++++++     =++++++++++++++-     =+++++++       +++++++=   +++++++++++++++++++`;

const ASCII_LINUX = String.raw`                                        =***************:
                                      ********************+
                                    +***********************
                                   **************************
                                  ****************************
                                 .****************************+
                                 ******************************
                                 ******************************
                                 ***   *********.      ********.
                                 *+     :******         *******.
                                 *  =**  *****=  ****    ******.
                                 *. **** +****  +*****   ******
                                 ** ****=-....+:-****.  *******
                                 *** =.............+.  ********.
                                 ***...................-*******=
                                 *=.....................********
                                 **................:....********
                                 ***.=..........=....-  *********
                                ***= +....::.......*    *********+
                               .***    *........=        **********
                               ****                      ***********
                              ****:                       ***********:
                             *****                        ************+
                            *****.                         *************
                           ******                           *************
                          *****+                            -*************
                        :******                              **************
                       *******                                **************
                      ****+**                                  **+ **********.
                     **** **                                    ***==*********.
                    ****:**                                      ***+ *********
                   **** **                                        ***- *********
                  **** **+                                        **** +*********
                 ***** **                                          ***. *********+
                ***** +*+                                          ***= **********
               .***** **                                           -**. **********
               ****** +*                                            ** :**********=
               ******  +                                            *  ***********-
               ******+ :                                                    -*****
               *******                                            ****************
              -......**                                         +*****************+
            =.........***                                     =..*************+.....+
           *...........+**+                                   *...***********=.......*
     +**+................****                                 =...**********.........:
  *.......................*****=                              =....******+............+
 ..........................*******                            -........................*
 =..........................-******=                          :.........................-+
 .............................*****+                         +............................:*
  -............................***+                        -**..............................*.
  :.............................+                        *****...............................*
  ................................*:                  ********..............................+
 *.................................********==+***************:............................*.
 ...................................-************************..........................=+
.....................................***********************+.......................-*
 -+..................................******+++==+++*********-.....................*
     +*+:............................+                   =**+..................-+
            =**+=...................+                       *................*
                   :*+............+                          *.............*
                        .**+==+**                              +-.......=*`;

const ASCII_LINUX_LABEL = String.raw`                       =+++:
:++++++++++            +++++
   =++++                +++
   =++++                                                                                      .
   =++++                 ++         ++     :+=-           ++         ++    :::::::::          -
   =++++             ++++++     ++++++:++++++++++    :++++++     ++++++      +++++      +++-
   =++++               ++++       ++++.     -++++-      ++++       ++++       -++++    :++
   =++++               ++++       ++++.      =+++=      ++++       ++++         ++++  =+=
   =++++               ++++       ++++.      -+++=      ++++       ++++          ++++++
   -++++               ++++       ++++.      -+++=      ++++       ++++           +++++
   -++++        ===    ++++       ++++.      -+++=      ++++       ++++          ++:++++:
   -++++        +++    ++++       ++++.      -+++=      ++++       ++++        .++   +++++
   -++++        +++    ++++       ++++.      -+++=      +++++-     ++++       +++     =++++
:++++++++++++++++++  =++++++--  =+++++++=  =++++++++     +++++++++ ++++++= =+++++=    -++++++-`;

const ASCII_ANDROID = String.raw`                                   @@@                                          *@@
                                    @@#                                        -@@
                                     @@@                                      @@@
                                      @@+            @@@@@@@@@@@@            :@@
                                       @@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@   *@@
                                        @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                                     @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                                   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                                @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                              @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                             @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                           @@@@@@@@@@@@@@ @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@ @@@@@@@@@@@@@@
                          @@@@@@@@@@@@      @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@      @@@@@@@@@@@@
                         @@@@@@@@@@@@@       @@@@@@@@@@@@@@@@@@@@@@@@@@@@=      @@@@@@@@@@@@@
                        @@@@@@@@@@@@@@@    :@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@-    @@@@@@@@@@@@@@@
                       @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                      @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                     @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@*
                     @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                     @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
        @                                                                                                    @
   @@@@@@@@@@@      @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@      @@@@@@@@@@@
 @@@@@@@@@@@@@@@    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@    @@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@   @@@@@@@@@@@@@@@@@
 @@@@@@@@@@@@@@@    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@    @@@@@@@@@@@@@@@
   @@@@@@@@@@@      @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@      @@@@@@@@@@@
      @@@@@         @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@         @@@@@
                    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                    @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                     @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                      @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                       @@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                         #@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                    @@@@@@@@@@@@@@@@@            @@@@@@@@@@@@@@@@@
                                     @@@@@@@@@@@@@@@              @@@@@@@@@@@@@@@
                                      @@@@@@@@@@@@@                @@@@@@@@@@@@@
                                        @@@@@@@@@                    @@@@@@@@@`;

const ASCII_ANDROID_LABEL = String.raw`          ++++++                                             =+++++++                                            =+++:                =+++++++
         ++++++++                                               +++++                                            +++++                   +++++
         ++++++++                                                ++++                                             +++                     ++++
        ++++  ++++                                               ++++                                                                     ++++
        ++++  ++++             ++     :+=-             ++        ++++      ++     :+=-        ++     :+=-          ++           ++        ++++
       ++++    ++++        ++++++:++++++++++     ++++++:+++++++++++++  ++++++:++++++     ++++++:++++++++++     ++++++     ++++++:+++++++++++++
       ++++    ++++          ++++.     -++++-      ++++.      -++++-     ++++.    =+       ++++.     -++++-      ++++       ++++.      -++++-
      ++++      ++++         ++++.      =+++=      ++++.       =+++=     ++++.             ++++.      =+++=      ++++       ++++.       =+++=
      ++++++++++++++         ++++.      -+++=      ++++.       -+++=     ++++.             ++++.      -+++=      ++++       ++++.       -+++=
     ++++++++++++++++        ++++.      -+++=      ++++.       -+++=     ++++.             ++++.      -+++=      ++++       ++++.       -+++=
     ++++        ++++        ++++.      -+++=      ++++.       -+++=     ++++.             ++++.      -+++=      ++++       ++++.       -+++=
    ++++          ++++       ++++.      -+++=      ++++.       -+++=     ++++.             ++++.      -+++=      ++++       ++++.       -+++=
    ++++          ++++       ++++.      -+++=      ++++.       -+++=     ++++.             +++++-    -+++++-     ++++       ++++.       -+++=
=+++++++          ++++++=  =+++++++=  =++++++++  =+++++++=  =++++++++  =+++++++=            =++++++++++++++-   =++++++--  =+++++++=  =++++++++`;

const ASCII_ICON = {
  android: ASCII_ANDROID,
  linux: ASCII_LINUX,
  windows: ASCII_WINDOWS,
};

const ASCII_LABEL = {
  android: ASCII_ANDROID_LABEL,
  linux: ASCII_LINUX_LABEL,
  windows: ASCII_WINDOWS_LABEL,
};

const PLATFORM_ORDER = ['windows', 'linux', 'android'];
const RELEASES_URL = 'https://github.com/VirzaPixel/Drople/releases/latest';
const REPO_URL = 'https://github.com/VirzaPixel/Drople';

function detectClientOs() {
  if (typeof navigator === 'undefined') return 'linux';
  const ua = (navigator.userAgent || '').toLowerCase();
  const platform = (navigator.platform || '').toLowerCase();
  if (ua.includes('android')) return 'android';
  if (ua.includes('win') || platform.includes('win')) return 'windows';
  return 'linux';
}

function getInitialOs() {
  try {
    const param = new URLSearchParams(window.location.search).get('os');
    if (param && PLATFORM_ORDER.includes(param)) return param;
  } catch (_) {
    // Abaikan jika query string tidak valid.
  }
  return detectClientOs();
}

function pickAsset(assets, osId) {
  const files = assets.filter((asset) => asset?.name && asset?.url);
  if (osId === 'android') {
    return files.find((asset) => /\.apk$/i.test(asset.name));
  }
  if (osId === 'linux') {
    return files.find((asset) => /\.deb$/i.test(asset.name));
  }
  return (
    files.find((asset) => /setup\.exe$/i.test(asset.name)) ||
    files.find((asset) => /\.exe$/i.test(asset.name)) ||
    files.find((asset) => /\.zip$/i.test(asset.name))
  );
}

function readCachedRelease() {
  try {
    const raw = window.sessionStorage.getItem(RELEASE_CACHE_KEY);
    if (!raw) return null;
    const cached = JSON.parse(raw);
    if (!cached?.data || Date.now() - cached.at > RELEASE_CACHE_TTL) return null;
    return cached.data;
  } catch (_) {
    return null;
  }
}

function normalizeRelease(data) {
  return {
    tag: data.tag_name || '',
    htmlUrl: data.html_url || RELEASES_URL,
    publishedAt: data.published_at || '',
    assets: (data.assets || []).map((asset) => ({
      name: asset.name,
      url: asset.browser_download_url,
      size: asset.size,
    })),
  };
}

function ScrambleArt({ text, className, duration = 780, delay = 0 }) {
  const ref = useRef(null);

  useLayoutEffect(() => {
    const node = ref.current;
    if (!node) return undefined;

    const isAndroid =
      typeof document !== 'undefined' &&
      document.documentElement.classList.contains('is-android');
    const reduceMotion =
      !isAndroid &&
      typeof window !== 'undefined' &&
      typeof window.matchMedia === 'function' &&
      window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    if (reduceMotion) {
      node.textContent = text;
      return undefined;
    }

    const chars = Array.from(text);
    const total = chars.length;
    const isWhitespace = (char) => char === ' ' || char === '\n' || char === '\t' || char === '\r';

    const renderFrame = (settledCount) => {
      let output = '';
      for (let index = 0; index < total; index += 1) {
        const char = chars[index];
        if (isWhitespace(char) || index < settledCount) {
          output += char;
        } else {
          output += SCRAMBLE_CHARS[Math.floor(Math.random() * SCRAMBLE_CHARS.length)];
        }
      }
      node.textContent = output;
    };

    renderFrame(0);
    let rafId = 0;
    let startAt = 0;
    let lastPaint = 0;
    let running = false;

    const stop = () => {
      running = false;
      if (rafId) cancelAnimationFrame(rafId);
      rafId = 0;
    };

    const tick = (now) => {
      if (!running) return;
      if (!startAt) startAt = now + delay;
      if (now < startAt) {
        rafId = requestAnimationFrame(tick);
        return;
      }
      const progress = Math.min((now - startAt) / duration, 1);
      if (progress >= 1) {
        node.textContent = text;
        running = false;
        return;
      }
      if (now - lastPaint >= 38) {
        lastPaint = now;
        const eased = progress * progress * (3 - 2 * progress);
        renderFrame(Math.floor(eased * total));
      }
      rafId = requestAnimationFrame(tick);
    };

    const run = () => {
      stop();
      renderFrame(0);
      startAt = 0;
      lastPaint = 0;
      running = true;
      rafId = requestAnimationFrame(tick);
    };

    let observer;
    if (typeof IntersectionObserver === 'function') {
      observer = new IntersectionObserver(
        (entries) => {
          entries.forEach((entry) => {
            if (entry.isIntersecting) run();
            else stop();
          });
        },
        { threshold: 0.2 }
      );
      observer.observe(node);
    } else {
      run();
    }

    return () => {
      stop();
      observer?.disconnect();
      node.textContent = text;
    };
  }, [text, duration, delay]);

  return (
    <pre ref={ref} className={className}>
      {text}
    </pre>
  );
}

function getInitialLanguage() {
  try {
    const saved = window.localStorage.getItem(LANG_STORAGE_KEY);
    if (saved && TRANSLATIONS[saved]) return saved;
  } catch (_) {
    // Bahasa default tetap Inggris bila localStorage tidak tersedia.
  }
  return DEFAULT_LANG;
}

function LanguageSwitch({ lang, onChange, label }) {
  const [stamp, setStamp] = useState(0);
  const [hovered, setHovered] = useState(null);

  function handleSelect(nextLang) {
    if (nextLang === lang) return;
    onChange(nextLang);
    setStamp((value) => value + 1);
  }

  const sweepStart = lang === 'id' ? '0px' : 'calc(var(--lang-cell) + 2px)';
  const sweepEnd = lang === 'id' ? 'calc(var(--lang-cell) + 2px)' : '0px';
  const slipTarget = hovered ?? lang;

  return (
    <div
      className="lang-switch"
      role="group"
      aria-label={label}
      data-active={lang}
      onPointerLeave={() => setHovered(null)}
    >
      <span
        className={`lang-switch-slip${hovered && hovered !== lang ? ' is-visible' : ''}`}
        style={{
          transform:
            slipTarget === 'id' ? 'translateX(calc(var(--lang-cell) + 2px))' : 'translateX(0)',
        }}
        aria-hidden="true"
      />
      <span className="lang-switch-pill" aria-hidden="true" />
      {stamp > 0 && (
        <span
          key={`${lang}-${stamp}`}
          className="lang-switch-sweep"
          style={{ '--sweep-from': sweepStart, '--sweep-to': sweepEnd }}
          aria-hidden="true"
        />
      )}
      {LANGUAGES.map((item) => (
        <button
          key={item.id}
          type="button"
          className={lang === item.id ? 'is-active' : ''}
          aria-pressed={lang === item.id}
          aria-label={item.name}
          title={item.name}
          lang={item.id}
          onClick={() => handleSelect(item.id)}
          onPointerEnter={(event) => {
            if (event.pointerType === 'mouse') setHovered(item.id);
          }}
          onPointerLeave={(event) => {
            if (event.pointerType === 'mouse') setHovered(null);
          }}
          onFocus={() => setHovered(item.id)}
          onBlur={() => setHovered(null)}
        >
          <span key={`${item.id}-${stamp}`} className="lang-code" aria-hidden="true">
            {item.short.split('').map((char, index) => (
              <span
                key={`${char}-${index}`}
                className="lang-glyph"
                style={{ '--glyph-index': index }}
              >
                <span>{char}</span>
              </span>
            ))}
          </span>
        </button>
      ))}
    </div>
  );
}

export default function App() {
  const [selectedOs, setSelectedOs] = useState(getInitialOs);
  const [release, setRelease] = useState(readCachedRelease);
  const [lang, setLang] = useState(getInitialLanguage);
  const [switchLang, setSwitchLang] = useState(lang);
  const [langPhase, setLangPhase] = useState('idle');
  const langOutTimerRef = useRef(null);
  const langInTimerRef = useRef(null);
  const pendingLangRef = useRef(lang);
  const tabRefs = useRef([]);

  const t = TRANSLATIONS[lang] || TRANSLATIONS[DEFAULT_LANG];
  const current = PLATFORMS[selectedOs];
  const version = (release?.tag || '').replace(/^v/i, '') || FALLBACK_VERSION;
  const assetByPlatform = Object.fromEntries(
    PLATFORM_ORDER.map((osId) => [osId, pickAsset(release?.assets || [], osId)])
  );
  const currentAsset = assetByPlatform[selectedOs];
  const currentDownloadUrl = currentAsset?.url || release?.htmlUrl || RELEASES_URL;

  useEffect(
    () => () => {
      clearTimeout(langOutTimerRef.current);
      clearTimeout(langInTimerRef.current);
    },
    []
  );

  useEffect(() => {
    if (release) return undefined;
    let cancelled = false;
    (async () => {
      try {
        const response = await fetch(RELEASE_API_URL, {
          headers: { Accept: 'application/vnd.github+json' },
        });
        if (!response.ok) throw new Error(`GitHub API ${response.status}`);
        const data = await response.json();
        if (cancelled) return;
        const normalized = normalizeRelease(data);
        setRelease(normalized);
        try {
          window.sessionStorage.setItem(
            RELEASE_CACHE_KEY,
            JSON.stringify({ at: Date.now(), data: normalized })
          );
        } catch (_) {
          // Cache opsional; abaikan jika sessionStorage tidak tersedia.
        }
      } catch (_) {
        // Fallback ke tautan rilis terbaru bila API gagal.
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [release]);

  useEffect(() => {
    document.documentElement.lang = lang;
    try {
      window.localStorage.setItem(LANG_STORAGE_KEY, lang);
    } catch (_) {
      // Preferensi bahasa opsional; abaikan jika localStorage tidak tersedia.
    }
  }, [lang]);

  useEffect(() => {
    document.title = t.meta.title(version);
    const meta = document.querySelector('meta[name="description"]');
    if (meta) meta.setAttribute('content', t.meta.description(version));
  }, [t, version]);

  useEffect(() => {
    try {
      const url = new URL(window.location.href);
      url.searchParams.set('os', selectedOs);
      window.history.replaceState(null, '', url.toString());
    } catch (_) {
      // Abaikan jika URL tidak dapat diperbarui.
    }
  }, [selectedOs]);

  useEffect(() => {
    const sections = Array.from(document.querySelectorAll('.reveal-section'));
    if (!sections.length) return;
    if (typeof IntersectionObserver === 'undefined') {
      sections.forEach((el) => el.classList.add('is-visible'));
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (entry.isIntersecting) {
            entry.target.classList.add('is-visible');
            observer.unobserve(entry.target);
          }
        });
      },
      { threshold: 0.08, rootMargin: '0px 0px -32px 0px' }
    );
    sections.forEach((el) => observer.observe(el));
    return () => observer.disconnect();
  }, []);

  function handleTabKeyDown(event, index) {
    let next = null;
    if (event.key === 'ArrowRight' || event.key === 'ArrowDown') {
      next = (index + 1) % PLATFORM_ORDER.length;
    } else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') {
      next = (index - 1 + PLATFORM_ORDER.length) % PLATFORM_ORDER.length;
    } else if (event.key === 'Home') {
      next = 0;
    } else if (event.key === 'End') {
      next = PLATFORM_ORDER.length - 1;
    }
    if (next === null) return;
    event.preventDefault();
    const nextOs = PLATFORM_ORDER[next];
    setSelectedOs(nextOs);
    tabRefs.current[next]?.focus();
  }

  function handleLanguageChange(nextLang) {
    if (!TRANSLATIONS[nextLang] || nextLang === pendingLangRef.current) return;

    pendingLangRef.current = nextLang;
    setSwitchLang(nextLang);
    clearTimeout(langOutTimerRef.current);
    clearTimeout(langInTimerRef.current);

    const isAndroid =
      typeof document !== 'undefined' &&
      document.documentElement.classList.contains('is-android');
    const reduceMotion =
      !isAndroid &&
      typeof window !== 'undefined' &&
      typeof window.matchMedia === 'function' &&
      window.matchMedia('(prefers-reduced-motion: reduce)').matches;

    if (reduceMotion) {
      setLang(nextLang);
      setLangPhase('idle');
      return;
    }

    setLangPhase('out');
    langOutTimerRef.current = setTimeout(() => {
      setLang(nextLang);
      setLangPhase('in');
      langInTimerRef.current = setTimeout(() => {
        setLangPhase('idle');
      }, 430);
    }, 180);
  }

  return (
    <div data-lang-phase={langPhase}>
      <a className="skip-link" href="#main">
        {t.skipLink}
      </a>

      <header className="site-header">
        <div className="container header-inner">
          <a className="brand" href="#home" translate="no">
            <span className="brand-name">Drople</span>
            <span className="brand-version">v{version}</span>
          </a>
          <div className="header-end">
            <nav className="site-nav lang-copy" aria-label={t.nav.label}>
              {NAV_ITEMS.map((item) => (
                <a key={item.id} href={item.href}>
                  {t.nav[item.id]}
                </a>
              ))}
            </nav>
            <LanguageSwitch
              lang={switchLang}
              onChange={handleLanguageChange}
              label={t.language.label}
            />
          </div>
        </div>
      </header>

      <main id="main">
        <section id="home" className="hero" aria-labelledby="home-heading">
          <div className="container hero-grid">
            <div className="hero-copy">
              <h1 id="home-heading" className="lang-copy">
                {t.hero.titlePrefix} <span translate="no">Drople</span>
              </h1>
              <p className="hero-lead lang-copy">
                {t.hero.leadA}
                <span translate="no">ADB</span>
                {t.hero.leadB}
                <span translate="no">.deb</span>
                {t.hero.leadC}
              </p>
              <CipherText />
            </div>

            <StackMatrix ariaLabel={t.stackAria} />
          </div>
        </section>

        <hr className="section-rule" aria-hidden="true" />

        <section id="preview" className="section preview-section reveal-section" aria-labelledby="preview-heading">
          <div className="container">
            <div className="section-head lang-copy">
              <h2 id="preview-heading">{t.preview.heading}</h2>
            </div>
            <div className="lang-copy">
              <AppPreview copy={t.preview} />
            </div>
          </div>
        </section>

        <hr className="section-rule" aria-hidden="true" />

        <section id="installation" className="section reveal-section" aria-labelledby="installation-heading">
          <div className="container">
            <div className="section-head lang-copy">
              <h2 id="installation-heading">{t.install.heading}</h2>
            </div>

            <div
              className="platform-tabs lang-copy"
              role="tablist"
              aria-label={t.install.tabsLabel}
            >
              {PLATFORM_ORDER.map((osKey, index) => {
                const item = PLATFORMS[osKey];
                const isSelected = selectedOs === osKey;
                return (
                  <button
                    key={osKey}
                    ref={(el) => {
                      tabRefs.current[index] = el;
                    }}
                    id={`tab-${osKey}`}
                    className="platform-tab"
                    type="button"
                    role="tab"
                    tabIndex={isSelected ? 0 : -1}
                    aria-selected={isSelected}
                    aria-controls={`panel-${osKey}`}
                    onClick={() => setSelectedOs(osKey)}
                    onKeyDown={(event) => handleTabKeyDown(event, index)}
                  >
                    <span className="platform-name">{item.tabLabel}</span>
                  </button>
                );
              })}
            </div>

            <div className="terminal" role="region" aria-label={t.install.terminalLabel}>
              <article
                id={`panel-${current.id}`}
                className="term-panel"
                role="tabpanel"
                aria-labelledby={`tab-${current.id}`}
              >
                <div className="term-body">
                  <div className="term-info lang-copy">
                    <span className="term-prompt-mark" aria-hidden="true">
                      $
                    </span>
                    <a
                      className="term-download"
                      href={currentDownloadUrl}
                      target="_blank"
                      rel="noopener noreferrer"
                    >
                      <span className="term-download-mark" aria-hidden="true">
                        &gt;
                      </span>
                      <span>{t.install.cta[current.id]}</span>
                      <span className="term-cursor" aria-hidden="true">
                        _
                      </span>
                    </a>
                  </div>

                  <div className="term-art-pane" aria-hidden="true">
                    <div className="term-art-icon">
                      <ScrambleArt
                        key={`icon-${current.id}`}
                        className={`term-art term-art--${current.id}`}
                        text={ASCII_ICON[current.id]}
                      />
                    </div>
                    <div className="term-art-label-wrap">
                      <ScrambleArt
                        key={`label-${current.id}`}
                        className={`term-art-label term-art-label--${current.id}`}
                        text={ASCII_LABEL[current.id]}
                        duration={680}
                        delay={220}
                      />
                    </div>
                  </div>
                </div>
              </article>
            </div>
          </div>
        </section>

        <hr className="section-rule" aria-hidden="true" />

        <section id="about" className="section section-about reveal-section" aria-labelledby="about-heading">
          <div className="container">
            <div className="section-head about-head lang-copy">
              <h2 id="about-heading">{t.about.title}</h2>
            </div>

            <AboutTerminal t={t} />
          </div>
        </section>

        <hr className="section-rule" aria-hidden="true" />
      </main>

      <footer className="site-footer">
        <DropleWordmark />
        <p className="footer-credit lang-copy">
          <span>
            <span translate="no">Drople</span> v{version}, {t.footer.builtBy}
          </span>{' '}
          <a
            href={REPO_URL}
            target="_blank"
            rel="noopener noreferrer"
            aria-label={t.footer.repoAria}
          >
            <span aria-hidden="true">↗</span>
            <span translate="no">github.com/VirzaPixel/Drople</span>
          </a>
        </p>
      </footer>
    </div>
  );
}
