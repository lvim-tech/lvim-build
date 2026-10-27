-- Ninety-four recipes, one contract.
--
-- Every recipe is a small table with a `detect(ctx)` that returns actions, and the chooser, the
-- runner and the problem matcher all read those actions by field. A recipe that names a group
-- nothing orders is invisible; an argv list with a nil hole is a runner crash; a project recipe
-- with no markers is one that parses a file on every keystroke. None of that shows when the
-- recipe you are looking at happens to be right, which is the argument for checking all of them.
--
-- Then the behaviour: detection in a directory with no markers must produce nothing, a project
-- IS detected from its marker, and the per-root cache must be invalidated by a marker's mtime --
-- otherwise `:LvimBuild` keeps offering yesterday's targets.

local detect = require("lvim-build.detect")
local config = require("lvim-build.config")
local context = require("lvim-build.context")

--- Every recipe under recipes/. A module there without a `detect` is a HELPER, not a recipe --
--- `python_env` resolves which python a project's actions should run -- so the test for "is this a
--- recipe" is the contract itself, not the directory.
---@return table[]
local function recipes()
    local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
    local out = {}
    for name in vim.fs.dir(root .. "/lua/lvim-build/recipes") do
        local mod = name:match("^(.+)%.lua$")
        if mod then
            local ok, r = pcall(require, "lvim-build.recipes." .. mod)
            truthy(ok and type(r) == "table", ("recipes/%s does not load a table: %s"):format(name, tostring(r)))
            if type(r.detect) == "function" then
                r._module = mod
                out[#out + 1] = r
            end
        end
    end
    return out
end

local ALL = recipes()

describe("lvim-build: the recipe contract")

it("there are recipes to check", function()
    truthy(#ALL > 80, "the recipe set is the plugin's value (" .. #ALL .. ")")
end)

it("every recipe has a name, a kind and a detector", function()
    for _, r in ipairs(ALL) do
        truthy(type(r.name) == "string" and r.name ~= "", r._module .. " has no name")
        truthy(r.kind == "project" or r.kind == "file", ("%s has kind %q"):format(r._module, tostring(r.kind)))
        truthy(type(r.detect) == "function", r._module .. " has no detect()")
    end
end)

it("no two recipes share a name", function()
    local seen = {}
    for _, r in ipairs(ALL) do
        eq(nil, seen[r.name], ("%s and %s are both called %q"):format(tostring(seen[r.name]), r._module, r.name))
        seen[r.name] = r._module
    end
end)

it("a project recipe declares what the cache stamp should watch", function()
    -- Either literal `markers`, or -- when the marker is a GLOB that has to be found by a scan, as
    -- a .sln or .csproj is -- a `watch` that reports the file it found and its mtime. Without one
    -- of the two the per-root cache could never be invalidated.
    for _, r in ipairs(ALL) do
        if r.kind == "project" then
            local has_markers = type(r.markers) == "table" and #r.markers > 0
            local has_watch = type(r.watch) == "function"
            truthy(
                has_markers or has_watch,
                r._module .. " is a project recipe with neither markers nor a watch, so nothing can invalidate it"
            )
            for i, m in ipairs(r.markers or {}) do
                truthy(type(m) == "string" and m ~= "", ("%s markers[%d] is not a filename"):format(r._module, i))
            end
        end
    end
end)

it("a recipe in an empty directory offers nothing", function()
    -- Every project recipe stats its markers first; none are there, so none may answer.
    -- `ctx.file` must point INSIDE the directory: a marker lookup with no file searches upward
    -- from the WORKING directory instead, which is this checkout -- and it has both a Makefile and
    -- a .git, so recipes keyed on those answered. (They did.)
    local dir = vim.fn.tempname() .. "/empty"
    vim.fn.mkdir(dir, "p")
    local ctx = { root = dir, dir = dir, file = dir .. "/nothing.txt", filetype = "", bufnr = 0 }

    for _, r in ipairs(ALL) do
        if r.kind == "project" then
            local ok, actions = pcall(r.detect, ctx)
            truthy(ok, ("%s raised on an empty directory: %s"):format(r._module, tostring(actions)))
            eq(
                0,
                #(actions or {}),
                ("%s offered %d actions with no marker present"):format(r._module, #(actions or {}))
            )
        end
    end
end)

describe("lvim-build: the actions a recipe emits")

--- Every action every recipe emits for a project that has ALL the markers it declares -- which is
--- artificial, but it is the only way to see each recipe's actions without 94 fixtures.
---@return table[] actions
---@return table<table, string> origin  action → the recipe that emitted it
local function all_actions()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    local actions, origin = {}, {}
    for _, r in ipairs(ALL) do
        for _, m in ipairs(r.markers or {}) do
            local path = dir .. "/" .. m
            vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
            if vim.fn.filereadable(path) ~= 1 then
                vim.fn.writefile({ "" }, path)
            end
        end
    end
    local ctx = { root = dir, dir = dir, file = dir .. "/main.c", filetype = "c", bufnr = 0 }
    for _, r in ipairs(ALL) do
        local ok, got = pcall(r.detect, ctx)
        if ok then
            for _, a in ipairs(got or {}) do
                actions[#actions + 1] = a
                origin[a] = r._module
            end
        end
    end
    return actions, origin
end

local ACTIONS, ORIGIN = all_actions()

it("the recipes between them emit actions at all", function()
    truthy(#ACTIONS > 100, "with every marker present there should be plenty (" .. #ACTIONS .. ")")
end)

it("every action has a name and a runnable command", function()
    for _, a in ipairs(ACTIONS) do
        local who = ORIGIN[a]
        truthy(type(a.name) == "string" and a.name ~= "", who .. " emitted an action with no name")
        local cmd = a.cmd
        truthy(
            type(cmd) == "string" or type(cmd) == "table",
            ("%s action %q has cmd of type %s"):format(who, tostring(a.name), type(cmd))
        )
        if type(cmd) == "table" then
            truthy(#cmd > 0, ("%s action %q has an empty argv"):format(who, a.name))
            for i = 1, #cmd do
                truthy(
                    type(cmd[i]) == "string",
                    ("%s action %q argv[%d] is %s, not a string"):format(who, a.name, i, type(cmd[i]))
                )
            end
        else
            truthy(cmd ~= "", ("%s action %q has an empty command"):format(who, a.name))
        end
    end
end)

it("every action names a group, and the set of groups is the one the chooser expects", function()
    -- A group outside `config.order` is not lost -- the chooser appends it after the ordered ones
    -- and falls back to a blue accent -- so this is not a correctness gate. What it is worth
    -- pinning is the SET: a new group appearing is a decision somebody should make about the order
    -- and the colours, not a surprise.
    local seen = {}
    for _, a in ipairs(ACTIONS) do
        truthy(
            type(a.group) == "string" and a.group ~= "",
            ORIGIN[a] .. " action " .. tostring(a.name) .. " has no group"
        )
        seen[a.group] = (seen[a.group] or 0) + 1
    end
    local names = vim.tbl_keys(seen)
    table.sort(names)
    eq({ "Bench", "Build", "Format", "Lint", "Run", "Test" }, names, "the groups the recipes emit")

    for _, g in ipairs(config.order) do
        truthy(seen[g], g .. " is ordered but no recipe emits it")
    end
    eq(
        nil,
        config.colors["Format"],
        "Format is emitted but not ordered: it shows after the ordered groups, on the fallback accent"
    )
end)

it("every group the chooser orders has a colour", function()
    for _, g in ipairs(config.order) do
        truthy(type(config.colors[g]) == "string" and config.colors[g] ~= "", g .. " has no accent")
    end
end)

it("cwd and matcher, where given, are strings", function()
    for _, a in ipairs(ACTIONS) do
        if a.cwd ~= nil then
            truthy(type(a.cwd) == "string" and a.cwd ~= "", ORIGIN[a] .. " action " .. a.name .. " has a bad cwd")
        end
        if a.matcher ~= nil then
            truthy(type(a.matcher) == "string" and a.matcher ~= "", ORIGIN[a] .. " action " .. a.name .. " matcher")
        end
    end
end)

it("two actions of one recipe do not share a name", function()
    -- The name is the memory key for "run the last build", so a duplicate would overwrite it.
    local by_recipe = {}
    for _, a in ipairs(ACTIONS) do
        local who = ORIGIN[a]
        by_recipe[who] = by_recipe[who] or {}
        eq(nil, by_recipe[who][a.name], ("%s emits %q twice"):format(who, a.name))
        by_recipe[who][a.name] = true
    end
end)

describe("lvim-build: detecting a real project")

--- A project directory with `files` written into it, and the context for it.
---@param files table<string, string>
---@return table ctx
local function project(files)
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    for name, body in pairs(files) do
        vim.fn.writefile(vim.split(body, "\n", { plain = true }), dir .. "/" .. name)
    end
    detect.reset()
    return { root = dir, dir = dir, file = dir .. "/src/main.rs", filetype = "rust", bufnr = 0 }, dir
end

it("a cargo project offers the cargo verbs", function()
    local ctx = project({ ["Cargo.toml"] = '[package]\nname = "x"\n' })
    local names = {}
    for _, a in ipairs(detect.actions(ctx)) do
        names[a.name] = a
    end
    truthy(names["cargo build"], "a Cargo.toml is a cargo project: " .. vim.inspect(vim.tbl_keys(names)))
    truthy(names["cargo test"])
    eq("rust", names["cargo build"].matcher, "so its output is parsed by the rustc matcher")
    eq({ "cargo", "build" }, names["cargo build"].cmd)
end)

it("an empty project offers no project actions", function()
    local ctx = project({})
    local was = config.single_file
    config.single_file = false
    local actions = detect.actions(ctx)
    config.single_file = was
    eq(0, #actions, "nothing is there to build: " .. vim.inspect(actions))
end)

it("a second call is answered from the cache", function()
    local ctx = project({ ["Cargo.toml"] = '[package]\nname = "x"\n' })
    local first = detect.actions(ctx)
    local second = detect.actions(ctx)
    eq(#first, #second)
    truthy(rawequal(first[1], second[1]), "the same action objects, i.e. nothing was re-parsed")
end)

it("touching a marker invalidates the cache", function()
    local ctx, dir = project({ Makefile = "build:\n\techo one\n" })
    local first = detect.actions(ctx)
    truthy(#first > 0, "a Makefile should offer its targets: " .. vim.inspect(first))

    -- A new target AND a new mtime: the stamp is the markers' paths plus their mtimes.
    vim.fn.writefile({ "build:", "\techo one", "", "extra:", "\techo two" }, dir .. "/Makefile")
    vim.uv.fs_utime(dir .. "/Makefile", os.time() + 5, os.time() + 5)

    local second = detect.actions(ctx)
    local names = {}
    for _, a in ipairs(second) do
        names[a.name] = true
    end
    truthy(names["make extra"], "a changed marker must be re-parsed: " .. vim.inspect(vim.tbl_keys(names)))
end)

it("a recipe that raises costs only itself", function()
    local was = config.recipes
    config.recipes = {
        ["lvim-build-spec-broken"] = {
            kind = "project",
            detect = function()
                error("this recipe is broken")
            end,
        },
    }
    detect.reset()

    local ctx = project({ ["Cargo.toml"] = '[package]\nname = "x"\n' })
    local ok, actions = pcall(detect.actions, ctx)

    config.recipes = was
    detect.reset()

    truthy(ok, "one broken recipe must not take the chooser with it: " .. tostring(actions))
    local names = {}
    for _, a in ipairs(actions) do
        names[a.name] = true
    end
    truthy(names["cargo build"], "and the working recipes still answer")
end)

it("a user recipe overrides a built-in of the same name", function()
    local was = config.recipes
    config.recipes = {
        cargo = {
            name = "cargo",
            kind = "project",
            markers = { "Cargo.toml" },
            detect = function(ctx)
                return { { name = "my own cargo", group = "Build", cmd = { "true" }, cwd = ctx.root } }
            end,
        },
    }
    detect.reset()

    local ctx = project({ ["Cargo.toml"] = '[package]\nname = "x"\n' })
    local names = {}
    for _, a in ipairs(detect.actions(ctx)) do
        names[a.name] = true
    end

    config.recipes = was
    detect.reset()

    truthy(names["my own cargo"], "the user's recipe runs")
    eq(nil, names["cargo build"], "and replaces the built-in of the same name rather than joining it")
end)
