#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p minecraft/build/sdk
javac --release 17 -d minecraft/build/sdk minecraft/src/main/java/org/analine/bridge/*.java
jar --create --file minecraft/build/analine-bridge-sdk.jar -C minecraft/build/sdk org -C . LICENSE
javac --release 17 -cp minecraft/build/analine-bridge-sdk.jar -d minecraft/build/sdk minecraft/tests/BridgeTest.java
java -ea -cp minecraft/build/sdk BridgeTest "$1"
