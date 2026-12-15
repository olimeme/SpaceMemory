#!/bin/zsh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p build/parking-test
cat Sources/SpaceMemoryCore/WindowManager.swift Tests/Parking/Scenarios.inc > build/parking-test/WindowManager.swift
sources=(Sources/SpaceMemoryCore/*.swift)
sources=(${sources:#*/(WindowManager|App|Checks|Shortcut).swift})
swiftc "${sources[@]}" build/parking-test/WindowManager.swift Tests/Parking/main.swift -o build/parking-test/check
build/parking-test/check
