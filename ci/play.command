#!/bin/bash
# 더블클릭하면 이 폴더를 로컬 서버로 열고 브라우저에서 게임을 띄운다. (창을 닫으면 서버 종료)
cd "$(dirname "$0")"
PORT=8060
(sleep 1; open "http://localhost:$PORT/index.html") &
python3 -m http.server $PORT
