# All paths are relative to the checkout. Keep the renderer's forced include
# separate from the warnings used for the application's own sources.
.DELETE_ON_ERROR:
.PHONY: all
all: $(objects)

deps = -MMD -MP -MF $(@:.o=.d)
$(out)/renderer.o: $(mac)/metal_mac.m $(out)/clang.config $(ui)/Native.mk
	xcrun clang $(flags) $(deps) -include $(ui)/Metal/HGFontSmoothing.h -c $< -o $@

vpath %.m $(ui)/Native $(ui)/Native/Backend $(ui)/Metal
$(out)/%.o: %.m $(out)/clang.config $(ui)/Native.mk
	xcrun clang $(flags) $(deps) -Wall -Werror -Wextra -c $< -o $@

-include $(objects:.o=.d)
