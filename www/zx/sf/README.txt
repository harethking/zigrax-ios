Stockfish 19 (Lite NNUE, single-threaded WebAssembly build)

ZIGRAX uses this engine for game analysis, deep analysis, the position explainer
and the admin anti-cheat checks. The ZIGRAX engine still plays the bot levels,
puzzles and endgames.

Stockfish is free software by the Stockfish developers, licensed under the
GNU General Public License version 3 (see COPYING.txt).
  Stockfish:            https://stockfishchess.org  ·  https://github.com/official-stockfish/Stockfish
  WebAssembly build:    stockfish.js 19.0.1 by Nathan Rugg (GPL v3)
                        https://github.com/nmrugg/stockfish.js/releases/tag/v19.0.1
  Lite network:         https://tests.stockfishchess.org/nns?network_name=nn-61e7af4bb97d

Android app: the same Stockfish 19 with the same lite network, built natively for phones
(app/src/main/jniLibs/<abi>/libzxsf*.so) from the same stockfish.js 19.0.1 source with the
Android NDK (make build ARCH=armv8|armv8-dotprod|armv7-neon|x86-64-sse41-popcnt COMP=ndk LITE_NET=yes;
only fix: uci->loop() in main.cpp). Build script: https://github.com/harethking/zigrax-web/blob/main/.github/workflows/sf-android.yml

ZIGRAX uses these files unchanged and talks to the engine through the UCI protocol.
The complete corresponding source code of this engine build is linked from
  https://zigrax-legal.vercel.app/source/

Strong engine (Android, downloaded on request): the official Stockfish 19 (tag sf_19,
https://github.com/official-stockfish/Stockfish) built with the Android NDK without an embedded
network (make build ARCH=armv8|armv8-dotprod|armv7-neon|x86-64-sse41-popcnt COMP=ndk
EXTRACXXFLAGS=-DNNUE_EMBEDDING_OFF), shipped as jniLibs/<abi>/libzxsfx*.so, unchanged source.
When the user asks for deeper analysis the app downloads the official network nn-1a298aa575a0.nnue
from https://tests.stockfishchess.org/api/nn/ (or github.com/official-stockfish/networks) and checks
it against the SHA-256 in its name. Build script: harethking/zigrax-ios .github/workflows/sf-android-full.yml
