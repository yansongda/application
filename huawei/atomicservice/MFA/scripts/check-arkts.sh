#!/bin/bash
# ArkTS 编译 + 用例编译校验（无需 DevEco 界面）。
#
# 用法：
#   DEVECO=/Applications/DevEco-Studio.app ./scripts/check-arkts.sh
#
# 覆盖范围：
#   1. debug / release 两种构建模式的 ArkTS 编译（release 会走到「ENV=prod 字面量比较」那条路径）；
#   2. ohosTest 套件编译（校验真机用例）；
#   3. entry/src/test 下本地单测的**编译**校验（ArkTS 不会单独编译 src/test，
#      这里把它们临时复制进 ohosTest 编译一遍，跑完自动还原——来源见 AGENTS.md「测试」）。
#
# 说明：签名材料缺失的机器上 `SignHap` 必然失败（bundle 只能停在未签名产物），
# 因此本脚本以「CompileArkTS 是否完成」为判据，不把 SignHap 失败视为失败。
set -u
cd "$(dirname "$0")/.." || exit 1

DEVECO="${DEVECO:-/Applications/DevEco-Studio.app}"
HVIGORW="$DEVECO/Contents/tools/hvigor/bin/hvigorw"
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-$DEVECO/Contents/sdk}"
export JAVA_HOME="${JAVA_HOME:-$DEVECO/Contents/jbr/Contents/Home}"
export PATH="$JAVA_HOME/bin:$PATH"

if [ ! -x "$HVIGORW" ]; then
  echo "FAIL 找不到 hvigorw：${HVIGORW}（用 DEVECO=... 指定 DevEco Studio 安装目录）"
  exit 1
fi

fail=0
run() {
  local label="$1" task="$2"
  shift 2

  local out compiled errs
  out=$("$HVIGORW" "$@" --no-daemon 2>&1)
  compiled=$(printf '%s\n' "$out" | grep -cE "Finished :$task.*CompileArkTS" || true)
  errs=$(printf '%s\n' "$out" | grep -E "ArkTS:ERROR|ERROR: Failed :" | grep -v SignHap || true)

  if [ "$compiled" -lt 1 ] || [ -n "$errs" ]; then
    echo "FAIL [$label]"
    printf '%s\n' "$out" | grep -E "ERROR|error" | head -30
    fail=1
    return
  fi

  echo "ok   [$label]"
}

run "main/debug" "entry:default" --mode module -p product=default -p buildMode=debug -p module=entry@default assembleHap
run "main/release" "entry:default" --mode module -p product=default -p buildMode=release -p module=entry@default assembleHap
run "ohosTest" "entry:ohosTest" --mode module -p product=default -p buildMode=debug -p module=entry@ohosTest assembleHap

# ── 本地单测：临时拷进 ohosTest 编译，跑完还原 ──
DST=entry/src/ohosTest/ets/test
LIST=$DST/List.test.ets
BAK=$DST/List.test.ets.bak

restore() {
  rm -f "$DST"/*.local.test.ets
  if [ -f "$BAK" ]; then mv "$BAK" "$LIST"; fi
}
restore
trap restore EXIT

cp "$LIST" "$BAK"

imports=""
bodies=""
for f in entry/src/test/*.test.ets; do
  base=$(basename "$f" .test.ets)

  if [ "$base" = "List" ]; then continue; fi

  sed "s#from '\.\./main/ets/#from '../../../main/ets/#g" "$f" > "$DST/$base.local.test.ets"
  imports="${imports}import ${base}Local from './$base.local.test';"$'\n'
  bodies="${bodies}  ${base}Local();"$'\n'
done

{
  echo "import abilityTest from './Ability.test';"
  printf '%s' "$imports"
  echo "export default function testsuite() {"
  echo "  abilityTest();"
  printf '%s' "$bodies"
  echo "}"
} > "$LIST"

run "local-tests" "entry:ohosTest" --mode module -p product=default -p buildMode=debug -p module=entry@ohosTest assembleHap

exit "$fail"
