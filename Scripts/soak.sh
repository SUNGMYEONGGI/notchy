#!/bin/bash
# 실행 중인 MyNotch의 CPU와 메모리를 기록하고 요약한다. 사용법: Scripts/soak.sh [분] [간격(초)]
# 앱을 켜거나 끄지 않는다. 기록은 ~/Library/Logs/MyNotch에 남는다.
set -uo pipefail
minutes=${1:-10} step=${2:-30}
# 테스트 호스트도 이름이 같으므로 설치한 앱만 찾는다.
pid=$(pgrep -nf "^/Applications/MyNotch.app/") || { echo "설치한 MyNotch가 실행 중이 아닙니다"; exit 1; }
folder=~/Library/Logs/MyNotch; mkdir -p "$folder"
log="$folder/soak-$(date +%Y%m%d-%H%M%S).csv"; echo "time,cpu_seconds,rss_mb" > "$log"
seconds() { awk -F'[:-]' '{ s=0; for (i=1; i<=NF; i++) s = s*(NF-i==2 && NF==4 ? 24 : 60) + $i; print s }'; }
began=$(date +%s); start_text=$(date '+%Y-%m-%d %H:%M:%S'); end=$((began + minutes * 60))
while line=$(ps -o time=,rss= -p "$pid"); do
    read -r cpu rss <<<"$line"
    echo "$(date '+%F %T'),$(echo "$cpu" | seconds),$((rss / 1024))" >> "$log"
    [ "$(date +%s)" -ge "$end" ] && break
    sleep "$step"
done
alive="끝까지 실행됨"; kill -0 "$pid" 2>/dev/null || alive="중간에 종료됨"
wakes=$(pmset -g log | awk -v s="$start_text" '$1" "$2 >= s && $4 == "Wake"' | wc -l | tr -d ' ')
crashes=$(find ~/Library/Logs/DiagnosticReports -name 'MyNotch-*' -newermt "$start_text" 2>/dev/null | wc -l | tr -d ' ')
awk -F, -v e=$(( $(date +%s) - began )) -v a="$alive" -v w="$wakes" -v c="$crashes" '
    NR==2 { first=$2 } NR>1 { last=$2; if ($3>max) max=$3; rss=$3 }
    END { printf "%s, %d분, CPU 평균 %.2f%%, 메모리 마지막 %dMB 최대 %dMB, 절전 복귀 %d회, 비정상 종료 %d건\n", a, e/60, (last-first)/e*100, rss, max, w, c }' "$log"
echo "기록: $log"
