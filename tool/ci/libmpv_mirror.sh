#!/usr/bin/env bash
# Copie de la libmpv LGPL de Windows, et de ses sources, dans une version du
# dépôt OMNIA (CHANTIERS T.4).
#
# La libmpv vient de zhongfly/mpv-winbuild, variante « lgpl » : mpv sous
# LGPL 2.1 ou plus, FFmpeg sous LGPL 3. Ce dépôt ne garde ses versions que
# deux semaines environ : la compilation d'OMNIA ne doit pas en dépendre. Ce
# script la recopie une fois pour toutes dans la version « $tag » du dépôt
# OMNIA — d'où la télécharge le CMakeLists.txt de
# third_party/media_kit_libs_windows_video —, avec le code source de mpv et
# de FFmpeg aux commits exacts : la LGPL demande qu'on puisse l'obtenir au
# même endroit que la bibliothèque.
#
# La version est une pré-version, jamais marquée « dernière » : la mise à jour
# intégrée d'OMNIA lit la dernière version publiée, et ne doit pas tomber sur
# celle-ci.
#
# Usage : bash tool/ci/libmpv_mirror.sh   (GH_TOKEN et GITHUB_REPOSITORY requis)
set -euo pipefail

tag='libmpv-lgpl-20261222'
archive='mpv-dev-lgpl-x86_64-20261222-git-af4a2cd749.7z'
sha256='3d9ce512900fa2978c2f928c2fc457ffc6f65ca40ac0fc57b377847386d75771'
origin="https://github.com/zhongfly/mpv-winbuild/releases/download/2026-12-22-af4a2cd749/$archive"
build_log='https://github.com/zhongfly/mpv-winbuild/actions/runs/51052156239'
mpv_commit='af4a2cd74959d5f734f3d772dae7362c661cf740'
ffmpeg_commit='43ba63865'
repo="${GITHUB_REPOSITORY:?}"

present() {
  gh release view "$tag" --repo "$repo" --json assets --jq '.assets[].name' 2>/dev/null |
    grep -qx "$1"
}

if present "$archive"; then
  echo "::notice title=libmpv LGPL::$archive est déjà dans la version $tag du dépôt."
  exit 0
fi

work="${RUNNER_TEMP:-/tmp}/libmpv-mirror"
mkdir -p "$work"
cd "$work"

echo "Téléchargement de $origin"
curl -fL --retry 4 --retry-delay 5 -o "$archive" "$origin"
echo "$sha256  $archive" | sha256sum -c -

files=("$archive")
fetch_source() {
  local name="$1" url="$2"
  if curl -fL --retry 4 --retry-delay 5 -o "$name" "$url"; then
    files+=("$name")
  else
    echo "::warning title=libmpv LGPL::Source introuvable : $url — à joindre à la main à la version $tag."
  fi
}
fetch_source "mpv-source-$mpv_commit.tar.gz" \
  "https://github.com/mpv-player/mpv/archive/$mpv_commit.tar.gz"
fetch_source "ffmpeg-source-$ffmpeg_commit.tar.gz" \
  "https://github.com/FFmpeg/FFmpeg/archive/$ffmpeg_commit.tar.gz"

notes=$(cat <<EOF
Bibliothèque de lecture embarquée par OMNIA sous Windows. Ce n'est pas une version d'OMNIA.

- libmpv, construite par zhongfly/mpv-winbuild (variante « lgpl », x86_64) : mpv sous GNU LGPL 2.1 ou ultérieure, FFmpeg sous GNU LGPL 3.
- mpv : commit $mpv_commit
- FFmpeg : commit $ffmpeg_commit
- Construction, versions de chaque dépendance : $build_log
- Empreinte SHA-256 de l'archive : $sha256

Les archives « *-source-* » contiennent le code source correspondant, et les textes des licences (LICENSE.LGPL pour mpv, COPYING.LGPLv3 pour FFmpeg).

Vous pouvez remplacer cette bibliothèque par votre propre version : c'est le fichier libmpv-2.dll, à côté d'omnia.exe.
EOF
)

if gh release view "$tag" --repo "$repo" >/dev/null 2>&1; then
  gh release upload "$tag" "${files[@]}" --repo "$repo" --clobber
else
  gh release create "$tag" "${files[@]}" --repo "$repo" \
    --prerelease --latest=false \
    --title 'libmpv LGPL pour Windows — 22 décembre 2026' \
    --notes "$notes"
fi
echo "::notice title=libmpv LGPL::$archive et ses sources copiées dans la version $tag."
