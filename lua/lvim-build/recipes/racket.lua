-- lvim-build.recipes.racket: a racket project. Every action here drives `raco` (the Racket
-- command tool), which is NOT what lvim-lang's racket provider resolves (that is the `racket`
-- interpreter) — so, unlike the sibling recipes, this one has no toolchain-resolved binary and
-- runs `raco` from PATH.
--
---@module "lvim-build.recipes.racket"

local context = require("lvim-build.context")

---@type LvimBuildRecipe
return {
    name = "racket",
    kind = "project",
    markers = { "info.rkt" },
    ---@param ctx LvimBuildContext
    ---@return LvimBuildAction[]
    detect = function(ctx)
        local marker = context.marker(ctx, { "info.rkt" })
        if not marker then
            return {}
        end
        local cwd = vim.fs.dirname(marker)
        local function act(name, group, argv)
            return { name = name, group = group, cmd = argv, cwd = cwd }
        end
        return {
            act("raco make", "Build", { "raco", "make", "." }),
            act("raco test", "Test", { "raco", "test", "." }),
        }
    end,
}
