#!/bin/bash
# Comprobaciones de la lógica pura de la app, sin Xcode ni tus datos.
#   ./run.sh
set -euo pipefail
cd "$(dirname "$0")"
SRC=../Congruence
OUT="${TMPDIR:-/tmp}/congruence-tests-bin"
swiftc -O -o "$OUT" \
  "$SRC"/Models/Dates.swift "$SRC"/Models/JSONValue.swift "$SRC"/Models/JSONRecord.swift \
  "$SRC"/Models/Habit.swift "$SRC"/Models/HabitsDocument.swift "$SRC"/Models/Pillars.swift "$SRC"/Models/Whoop.swift "$SRC"/Models/BodyEngine.swift "$SRC"/Models/Body.swift "$SRC"/Stores/BodyStore.swift \
  "$SRC"/Models/Diary.swift "$SRC"/Models/Tasks.swift "$SRC"/Models/TaskParse.swift "$SRC"/Services/JSONMerge.swift "$SRC"/Models/Finance.swift "$SRC"/Models/FinanceEngine.swift \
  "$SRC"/Stores/DiskWriter.swift "$SRC"/Stores/StoreRecovery.swift "$SRC"/Stores/UndoCenter.swift \
  "$SRC"/Stores/HabitStore.swift "$SRC"/Stores/DiaryStore.swift "$SRC"/Stores/DiaryStore+Tasks.swift \
  "$SRC"/Services/DayClock.swift \
  support.swift main.swift
"$OUT"
