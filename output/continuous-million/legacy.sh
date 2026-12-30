#!/bin/bash
set -eu
cd "$(dirname "$0")/../.."
old="$PWD/.build/continuous-million/legacy"
mkdir -p "$old/speed"
git archive 69264ddd | tar xf - -C "$old"
cp output/continuous-million/legacy/* "$old/speed/"
bash "$old/speed/build.sh"
