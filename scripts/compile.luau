-- Compiles every .luau file under the given folders with the real Luau compiler (Lune's @lune/luau),
-- so compile-time limits that type checkers miss fail the check: e.g. "Out of local registers"
-- (> 200 locals live in one function, typically a module's top level).
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local failed, count = 0, 0
local function walk(dir: string)
	for _, name in fs.readDir(dir) do
		local path = dir .. "/" .. name
		if fs.isDir(path) then
			walk(path)
		elseif string.match(name, "%.luau$") then
			count += 1
			local ok, err = pcall(luau.compile, fs.readFile(path))
			if not ok then
				failed += 1
				print(`{path}: {err}`)
			end
		end
	end
end

for _, root in process.args do
	walk(root)
end
print(`compiled {count} files, {failed} failed`)
if failed > 0 then
	process.exit(1)
end
