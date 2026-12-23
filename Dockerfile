# Krasnalowe Szachy 2.0: środowisko do budowania programu na Windows x64.
#
# cobc zbudowany z --host=x86_64-w64-mingw32 jest programem .exe i nie uruchomi
# się w kontenerze. Dlatego GnuCOBOL budujemy dwa razy, z tych samych źródeł:
#   /opt/cobol-native  cobc działający w Linuksie (tłumaczy COBOL na C),
#   /opt/win64         libcob i GMP skros-kompilowane pod Windows.
# build.sh każe natywnemu cobc użyć kompilatora mingw i bibliotek z /opt/win64.

FROM ubuntu:24.04 AS builder

ARG GNUCOBOL_VERSION=3.2
ARG GNUCOBOL_SHA256=3bb48af46ced4779facf41fdc2ee60e4ccb86eaa99d010b36685315df39c2ee2
ARG RAYLIB_VERSION=6.0
ARG RAYLIB_SHA256=69688e025812c8132634c609c30938eda4a3fa14d63c4031108873a4d797e2d3

ENV DEBIAN_FRONTEND=noninteractive
SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

RUN sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/ubuntu.sources \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      build-essential ca-certificates curl dpkg-dev libgmp-dev m4 unzip xz-utils \
      gcc-mingw-w64-x86-64-posix binutils-mingw-w64-x86-64 mingw-w64-x86-64-dev \
 && rm -rf /var/lib/apt/lists/*

# GMP pod Windows, źródła z podpisanego archiwum Ubuntu. Łatki Ubuntu pomijamy, bo
# dotyczą tylko Linuksa i psują budowę pod Windows. Paczka nie zawiera dokumentacji,
# której szuka configure, stąd zastępczy doc/Makefile.in.
WORKDIR /tmp/gmp
RUN apt-get update && apt-get source --download-only gmp && rm -rf /var/lib/apt/lists/* \
 && dpkg-source --skip-patches -x gmp_*.dsc src \
 && cd src \
 && mkdir -p doc && echo 'all install: ;' > doc/Makefile.in \
 && ./configure --host=x86_64-w64-mingw32 --prefix=/opt/win64 \
      --enable-shared --disable-static \
 && make -j"$(nproc)" && make install

# Źródła GnuCOBOL
WORKDIR /tmp/gnucobol
RUN curl -fsSL --retry 3 -o src.tar.xz \
      "https://sourceforge.net/projects/gnucobol/files/gnucobol/${GNUCOBOL_VERSION}/gnucobol-${GNUCOBOL_VERSION}.tar.xz/download" \
 && echo "${GNUCOBOL_SHA256}  src.tar.xz" | sha256sum -c - \
 && mkdir src && tar -xf src.tar.xz -C src --strip-components=1

# 1) kompilator cobc dla Linuksa
RUN mkdir native && cd native \
 && ../src/configure --prefix=/opt/cobol-native --disable-nls \
      --without-db --without-curses --without-xml2 --without-json \
 && make -j"$(nproc)" && make install

# 2) biblioteka uruchomieniowa libcob dla Windows
RUN mkdir win64 && cd win64 \
 && ../src/configure --host=x86_64-w64-mingw32 --prefix=/opt/win64 \
      --enable-shared --disable-static --disable-nls \
      --without-db --without-curses --without-xml2 --without-json \
      CPPFLAGS=-I/opt/win64/include LDFLAGS=-L/opt/win64/lib \
 && make -j"$(nproc)" -C lib && make -j"$(nproc)" -C libcob install && make install-includeHEADERS

# Gotowa paczka raylib dla win64_mingw-w64
WORKDIR /tmp/raylib
RUN curl -fsSL --retry 3 -o raylib.zip \
      "https://github.com/raysan5/raylib/releases/download/${RAYLIB_VERSION}/raylib-${RAYLIB_VERSION}_win64_mingw-w64.zip" \
 && echo "${RAYLIB_SHA256}  raylib.zip" | sha256sum -c - \
 && unzip -q raylib.zip && mv raylib-*_win64_mingw-w64 /opt/raylib


FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      nasm gcc-mingw-w64-x86-64-posix binutils-mingw-w64-x86-64 mingw-w64-x86-64-dev \
      libgmp10 python3 python3-pil fonts-lobstertwo \
 && rm -rf /var/lib/apt/lists/*

COPY --from=builder /opt /opt

ENV PATH=/opt/cobol-native/bin:$PATH \
    LD_LIBRARY_PATH=/opt/cobol-native/lib \
    WIN64_PREFIX=/opt/win64 \
    RAYLIB_PREFIX=/opt/raylib

WORKDIR /work
CMD ["bash", "./build.sh"]
