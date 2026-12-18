CXX ?= c++
CXXFLAGS ?= -O2 -std=c++20 -Wall -Wextra -Wpedantic
GODOT ?= godot
NATIVE := .build/relayfront-server
CONTENT := client/content
SERVER := $(wildcard server/*.cpp)
OUT ?= .build/evidence

.PHONY: bootstrap demo test acceptance verify release
bootstrap: $(NATIVE)
$(NATIVE): $(SERVER) $(wildcard server/*.hpp)
	mkdir -p .build
	$(CXX) $(CXXFLAGS) $(SERVER) -o $@

demo: bootstrap
	RELAYFRONT_SERVER="$(CURDIR)/$(NATIVE)" "$(GODOT)" --path client

test: bootstrap
	$(NATIVE) --content $(CONTENT) --validate
	$(NATIVE) --content $(CONTENT) --self-test
	python3 tools/acceptance.py --server $(NATIVE) --content $(CONTENT) --out $(OUT)
	python3 tools/verify.py $(OUT) --source . --server $(NATIVE) --negative-controls

acceptance: bootstrap
	python3 tools/acceptance.py --server $(NATIVE) --content $(CONTENT) --out $(OUT) --campaign
	python3 tools/verify.py $(OUT) --source . --server $(NATIVE) --negative-controls

verify:
	python3 tools/verify.py $(OUT) --source . --server $(NATIVE) --negative-controls

release:
	bash tools/package.sh "$(GODOT)"
