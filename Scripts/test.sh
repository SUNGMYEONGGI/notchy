#!/bin/bash
# 테스트를 한 번 빌드한 뒤 두 묶음으로 나눠 동시에 실행한다. 두 묶음을 합치면 전체 테스트다.
# 사용법: Scripts/test.sh              전체
#         Scripts/test.sh SuiteA SuiteB  지정한 스위트만
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
args=(-scheme MyNotch -destination 'platform=macOS' -derivedDataPath build/xcode.noindex)
# 테스트용 앱이 설치된 앱과 섞이지 않게 등록을 지운다. 폴더 이름의 .noindex는 Spotlight 검색을 막는다.
trap '/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/build/xcode.noindex/Build/Products/Debug/MyNotch.app" >/dev/null 2>&1' EXIT
report() { grep -E "error:|✘|Test run with|\*\* TEST" "$1" | sort -u; }
if ! xcodebuild build-for-testing "${args[@]}" >build/test-build.log 2>&1; then
    grep -E "error:" build/test-build.log | sort -u; echo "빌드 실패: build/test-build.log"; exit 1
fi
run() { # 이름, 나머지는 xcodebuild 인자
    local name=$1; shift
    rm -rf "build/test-$name.xcresult"
    xcodebuild test-without-building "${args[@]}" -resultBundlePath "build/test-$name.xcresult" "$@" >"build/test-$name.log" 2>&1
}
if [ $# -gt 0 ]; then
    only=(); for suite in "$@"; do only+=("-only-testing:MyNotchTests/$suite"); done
    run some "${only[@]}"; status=$?
    report build/test-some.log; exit $status
fi
# 화면과 키보드 포커스를 쓰는 묶음은 하나의 프로세스에서만 실행한다.
focus=(PanelTests TimerTests)
only=(); skip=()
for suite in "${focus[@]}"; do only+=("-only-testing:MyNotchTests/$suite"); skip+=("-skip-testing:MyNotchTests/$suite"); done
run focus "${only[@]}" & a=$!
run rest "${skip[@]}" & b=$!
wait $a; x=$?; wait $b; y=$?
report build/test-focus.log; report build/test-rest.log
exit $((x || y))
