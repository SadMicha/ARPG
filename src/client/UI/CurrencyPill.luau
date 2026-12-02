--!strict
-- CurrencyPill is now the CurrencyBar (UI_STYLE §4 v2): the same constructor, options and fields,
-- drawn as a big coin over a fading dark bar. Kept so existing screens keep working; new code
-- requires CurrencyBar directly.

local CurrencyBar = require(script.Parent.CurrencyBar)

export type Options = CurrencyBar.Options
export type CurrencyPill = CurrencyBar.CurrencyBar

local CurrencyPill = {}

function CurrencyPill.new(parent: Instance?, opts: Options): CurrencyPill
	return CurrencyBar.new(parent, opts)
end

return CurrencyPill
