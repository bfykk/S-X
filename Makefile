# S-X — 把任何睡眠态统一路由到 S3
#
#   make ssdt SLP_TYP=0x05   编译 ACPI 转换层 -> build/SSDT-SX.aml
#   make kext                编译 kext        -> build/S-X.kext
#   make dist                打包             -> dist/S-X.zip
#   make clean

KEXT     := S-X
VERSION  := 1.2.0
SLP_TYP  ?= 0x05
BUILD    := build
DIST     := dist
IASL     ?= iasl

.PHONY: all ssdt kext dist clean check

all: ssdt kext

ssdt:
	@mkdir -p $(BUILD)
	@if ! command -v $(IASL) >/dev/null 2>&1; then \
		echo "!! 需要 iasl（macOS: brew install acpica / Ubuntu: apt install acpica-tools）"; exit 1; fi
	sed 's/__SLP_TYP__/$(SLP_TYP)/g' ACPI/SSDT-SX.dsl > $(BUILD)/SSDT-SX.dsl
	$(IASL) -p $(BUILD)/SSDT-SX.aml $(BUILD)/SSDT-SX.dsl
	@echo "==> $(BUILD)/SSDT-SX.aml  SLP_TYP=$(SLP_TYP)"

kext:
	@mkdir -p $(BUILD)
	ARCH=x86_64 bash scripts/build-kext.sh

dist: all
	@mkdir -p $(DIST)
	rm -rf $(DIST)/payload && mkdir -p $(DIST)/payload
	cp -R $(BUILD)/$(KEXT).kext $(DIST)/payload/
	cp $(BUILD)/SSDT-SX.aml $(DIST)/payload/
	cp ACPI/SSDT-SX.dsl $(DIST)/payload/
	cp ACPI/patches.plist $(DIST)/payload/
	cp ACPI/OC-merge.plist $(DIST)/payload/
	cp README.md $(DIST)/payload/
	cp USAGE.md $(DIST)/payload/
	rm -f $(DIST)/$(KEXT).zip
	cd $(DIST)/payload && zip -qry ../$(KEXT).zip .
	@echo "==> $(DIST)/$(KEXT).zip"

check:
	bash scripts/check-env.sh || true

clean:
	rm -rf $(BUILD) $(DIST)
