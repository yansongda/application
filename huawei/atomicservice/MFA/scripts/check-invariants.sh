#!/bin/bash
# 关键不变式的机器校验（无需 DevEco / 无需设备）：改完对应文件后跑一次。
#
# 目前只覆盖**安全关键**的应用锁验证状态机（models/security/AppLock.ets）：
# 四个收尾出口（reset / onBackground / 结果回调 / 同步异常）必须共用 settleVerify，
# 它是 `_verifying` / `_instance` 的唯一写入点。数字变了就要能解释原因（见 docs/security.md）。
set -u
cd "$(dirname "$0")/.." || exit 1
F=entry/src/main/ets/models/security/AppLock.ets

if [ ! -f "$F" ]; then
  echo "FAIL 找不到 $F"
  exit 1
fi

fail=0
check() {
  local pattern="$1" expected="$2" desc="$3" actual
  actual=$(grep -c "$pattern" "$F")
  if [ "$actual" -ne "$expected" ]; then
    echo "FAIL ${desc}：期望 $expected 处，实际 $actual 处（pattern: ${pattern}）"
    fail=1
  else
    echo "ok   ${desc}（$actual 处）"
  fi
}

check "this._verifying = true" 1 "验证只在发起处置 true"
check "_verifying = false" 1 "复位只在 settleVerify 内"
check "_instance = undefined" 1 "实例清理只在 settleVerify 内"
check "_lastFinishedAt = " 2 "结束时间戳：settleVerify 内 + reset 清空"
check "settleVerify(" 5 "settleVerify：1 处定义 + 4 个出口"

exit "$fail"
