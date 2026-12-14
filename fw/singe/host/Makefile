# PC build of the Singe engine test harness (macOS / Linux).
#   make            -> singe_host (Lua numbers as float, like the core)
#   make DOUBLE=1   -> stock double Lua, for comparison
LUA = ../../lua-5.1.5/src
LUA_SRC = $(filter-out $(LUA)/lua.c $(LUA)/luac.c $(LUA)/print.c, $(wildcard $(LUA)/*.c))
CFLAGS ?= -O2 -g -Wall -Wno-unused-function
DEFS = $(if $(DOUBLE),,-DLUA_FLOAT32)

singe_host: host_main.c ../singe_engine.c ../singe_hal.h $(LUA_SRC)
	$(CC) $(CFLAGS) $(DEFS) -I$(LUA) -o $@ host_main.c ../singe_engine.c $(LUA_SRC) -lz -lm

clean:
	rm -f singe_host
