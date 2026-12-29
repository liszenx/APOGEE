#!/bin/bash
# Every RM-10 run: the fine mesh in one lane, the medium ones in the other. Six threads each.
cd "$(dirname "$0")/.."; PY=.tools/Scripts/python.exe
$PY cfd/rm10.py m160_re10 2 6 9000 &
( for n in m160_re10 m160_re24; do $PY cfd/rm10.py $n 1 6 4000 0.579; done; for n in m160_re10 m160_re24 m193_re9 m241_re9; do $PY cfd/rm10.py $n 1 6 4000; done ) &
wait
