#!/bin/bash
# 关键不变式的机器校验（无需 DevEco / 无需设备）：改完对应文件后跑一次。
#
# 覆盖两类：
# 1. 安全关键的应用锁验证状态机（models/security/AppLock.ets）：四个收尾出口必须共用
#    `settleVerify`，它是 `_verifying` / `_instance` 的唯一写入点（见 docs/security.md）；
# 2. 分层：`utils/` 必须是纯逻辑（不 import 任何 Kit、不依赖 `infra/`），否则本地单测跑不起来。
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

# ── 分层不变式：utils/ 必须是纯逻辑 ──
# 理由：本地单测（entry/src/test）不支持系统 API，utils/ 里只要出现 Kit 依赖，
# 依赖它的用例就无法在本地跑（模型、页面同理，所以它们的依赖也往 infra/ 收）。
utils_kit=$(grep -rnE "^import .*'@(kit|ohos)\." entry/src/main/ets/utils/ 2>/dev/null || true)
if [ -n "$utils_kit" ]; then
  echo "FAIL utils/ 里出现了 Kit 依赖（纯逻辑目录不得 import 系统 API）："
  printf '%s\n' "$utils_kit"
  fail=1
else
  echo "ok   utils/ 无 Kit 依赖（可本地单测）"
fi

utils_infra=$(grep -rn "from '\.\./infra/\|from './infra/" entry/src/main/ets/utils/ 2>/dev/null || true)
if [ -n "$utils_infra" ]; then
  echo "FAIL utils/ 依赖了 infra/（会把 Kit 间接拉进纯逻辑层）："
  printf '%s\n' "$utils_infra"
  fail=1
else
  echo "ok   utils/ 不依赖 infra/"
fi

exit "$fail"
