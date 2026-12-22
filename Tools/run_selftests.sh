#!/bin/bash
# 編譯並執行所有 Tools/*SelfTest(在任何目錄都可執行)。全過回傳 0。
# 用法:Tools/run_selftests.sh            # 全部
#       Tools/run_selftests.sh --fast    # 略過需要 Vision 的兩組(OCRService、MaskRender)
cd "$(dirname "$0")/.." || exit 1
OUT=$(mktemp -d)
S=ShareSafe
M=$S/Core/Models.swift
fail=0

run() {  # run <名稱> <來源檔...>   (最後一個是測試 main.swift)
  local name=$1; shift
  if ! swiftc -O "$@" -o "$OUT/$name" 2>"$OUT/$name.err"; then
    echo "FAIL  $name (編譯失敗)"; grep error "$OUT/$name.err" | head -3; fail=1; return
  fi
  if "$OUT/$name" >"$OUT/$name.log" 2>&1; then echo "PASS  $name"
  else echo "FAIL  $name"; tail -5 "$OUT/$name.log"; fail=1; fi
}

run Detector $M $S/Pipeline/ExtensionDictionary.swift $S/Pipeline/Detector.swift Tools/DetectorSelfTest/main.swift
run FrameGate $M $S/Pipeline/FrameGate.swift $S/Pipeline/FrameGateDiagnostics.swift $S/Pipeline/CoverageMap.swift \
  $S/Pipeline/MotionEstimator.swift $S/Metrics/MetricsLogger.swift Tools/FrameGateSelfTest/main.swift
run MotionEstimator $M $S/Pipeline/MotionEstimator.swift Tools/MotionEstimatorSelfTest/main.swift
run MetricsLogger $S/Metrics/MetricsLogger.swift Tools/MetricsLoggerSelfTest/main.swift
run PresenterControls $M $S/Pipeline/ExtensionDictionary.swift $S/Pipeline/Detector.swift $S/Pipeline/MaskRefiner.swift \
  $S/Render/Compositor.swift $S/Controls/ProtectionControls.swift $S/Controls/GlobalHotKey.swift Tools/PresenterControlsSelfTest/main.swift
if [ "$1" != "--fast" ]; then
  run OCRService $M $S/Pipeline/OCRService.swift Tools/OCRServiceSelfTest/main.swift
  run MaskRender $M $S/Pipeline/OCRService.swift $S/Pipeline/ExtensionDictionary.swift $S/Pipeline/Detector.swift \
    $S/Pipeline/MaskRefiner.swift $S/Render/Compositor.swift Tools/MaskRenderSelfTest/main.swift
fi
rm -rf "$OUT"
exit $fail
