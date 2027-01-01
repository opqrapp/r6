# All paths are relative to the checkout. Keep the external renderer
# separate from the warnings used for the application's own sources.
.DELETE_ON_ERROR:
.PHONY: all
all: $(objects)

deps = -MMD -MP -MF $(@:.o=.d)
$(out)/renderer.o: $(ui)/Metal/Renderer/HGRenderer.m $(mac)/metal_mac.m $(out)/clang.config $(ui)/Native.mk
	xcrun clang $(flags) $(deps) -c $< -o $@

vpath %.m $(ui)/Native $(ui)/Native/Backend $(ui)/Metal
$(out)/%.o: %.m $(out)/clang.config $(ui)/Native.mk
	xcrun clang $(flags) $(deps) -Wall -Werror -Wextra -c $< -o $@

-include $(objects:.o=.d)
