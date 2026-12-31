-- ForeverAHTooltip: online WoW Forever Auction House prices and the best time to buy / sell, right on
-- item tooltips (bags, bank, chat links, AH listings). A standalone friend addon: no SavedVariables and
-- no dependency on any other addon. Prices come from Data.lua (the public ``ForeverAHTooltip_Data``
-- chunk the hourly collector renders; Update-Prices.cmd refreshes it).
-- Pure WoW Lua 5.1 | Combat-lockdown safe | Secret-value safe (issecretvalue).
-- Tooltip block (up to 5 lines): Forever AH | Now <price>[ · Cheapest <min>] · 7d median <sold median> (<pct>)[ · 24h <24h median>]
--   [<verdict>],   Best buy: <window>  ~<price> (<pct>),   Best sell: <window>  ~<price> (<pct>)  - or, without a 3h time-of-day
--   pattern (hour slots -1),   Buy around: ~<p25> (<pct>),   Sell around: ~<p75> (<pct>)  -,   DE ~<disenchant value>
--   [(<signed pct> vs Now|Listed)],   Supply · Sells/day · Demand | data age. Unlisted gear that has a disenchant value
--   (v0.3 Data.lua, e.g. a soulbound dungeon drop): Forever AH | DE ~<price>[ (<signed pct> vs Listed)].
-- Slash: /faht (status) · /faht on|off · /faht local|utc (clock for the buy/sell windows).
-- Public API for other addons (see README): ForeverAHTooltip_Get(item) and, only while no other addon defines
-- it, the classic GetAuctionBuyout(item) in copper.

do
    -- ------------------------------------------------------------------------
    -- Midnight 16001 safety guards
    -- ------------------------------------------------------------------------
    local function IsSecretVal(v)
        if _G.issecretvalue then
            local ok, res = pcall(_G.issecretvalue, v)
            return ok and res == true
        end
        return false
    end

    local function SafeInCombat()
        if _G.InCombatLockdown then
            local ok, inCombat = pcall(_G.InCombatLockdown)
            if ok and not IsSecretVal(inCombat) and inCombat == true then
                return true
            end
        end
        return false
    end

    local function SafeStr(v, fallback)
        if IsSecretVal(v) or type(v) ~= "string" then
            return fallback
        end
        return v
    end

    local function SafeNum(v, fallback)
        if IsSecretVal(v) or type(v) ~= "number" then
            return fallback
        end
        return v
    end

    local function SafeCall1(fn, ...)
        if type(fn) ~= "function" then
            return nil
        end
        local ok, res = pcall(fn, ...)
        if not ok then
            return nil
        end
        return res
    end

    local function SafeRegisterEvent(frame, eventName)
        if frame and frame.RegisterEvent then
            return pcall(frame.RegisterEvent, frame, eventName)
        end
        return false
    end

    -- ------------------------------------------------------------------------
    -- Colours & constants
    -- ------------------------------------------------------------------------
    local HEADER_COLOR = "|cffd4a548" -- warm gold
    local GOLD, SILVER, COPPER = "|cffffd100", "|cffc7c7cf", "|cffeda55f"
    local EMERALD, AMBER, MUTED = "|cff3ddc84", "|cffffd100", "|cff8a8a8a"
    local STAMP_PREFIX = "Forever AH"
    local STUB_NOTICE = "Forever AH: run Update-Prices.cmd to load prices"
    local VENDOR_CUT = 0.95 -- 5% AH cut: a listing under floor(vendorSell / 0.95) is an INSTANT BUY
    local CHEAPEST_SHOW_RATIO = 0.95 -- "Cheapest" shows only when a listing sits >= 5% under Now (not 2-copper noise)
    local BIG_RATE = 100 -- sells/day from here up is shown as a comma-formatted whole number, below it with one decimal
    local STALE_AFTER_SEC = 3 * 3600
    local VERDICT_COLORS = {
        ["GREAT BUY"] = "|cff26ff59",
        ["GOOD BUY"] = "|cff73eb8c",
        ["INSTANT BUY"] = "|cff33ffb3", -- teal
        ["FAIR"] = "|cffe0e6f0",
        ["HIGH"] = "|cffffd940",
        ["OVERPRICED"] = "|cffff4d40",
    }
    local DEMAND = { -- demandConf: 0 = LOW, 1 = MED, 2 = HIGH
        [0] = { "LOW", "|cff9a9a9a" },
        { "MED", AMBER },
        { "HIGH", EMERALD },
    }

    local function FormatMoney(copper)
        -- Secret values must never reach tonumber: the engine raises on the conversion.
        if IsSecretVal(copper) then
            return "--"
        end
        local amount = tonumber(copper)
        if not amount then
            return "--"
        end
        local total = math.floor(amount + 0.5)
        local g = math.floor(total / 10000)
        local s = math.floor((total % 10000) / 100)
        local c = total % 100
        -- Compact but unambiguous: 15g · 15g 05s · 15g 05s 30c · 15g 00s 30c · 38s · 37s 80c · 7c
        if g > 0 then
            local parts = { GOLD .. g .. "g|r" }
            if s > 0 or c > 0 then
                parts[#parts + 1] = SILVER .. string.format("%02d", s) .. "s|r"
            end
            if c > 0 then
                parts[#parts + 1] = COPPER .. string.format("%02d", c) .. "c|r"
            end
            return table.concat(parts, " ")
        elseif s > 0 then
            if c > 0 then
                return SILVER .. s .. "s|r " .. COPPER .. string.format("%02d", c) .. "c|r"
            end
            return SILVER .. s .. "s|r"
        end
        return COPPER .. c .. "c|r"
    end

    -- Whole number with thousands separators: 6717 -> "6,717".
    local function FormatComma(n)
        local s = tostring(math.floor(n + 0.5))
        local k
        repeat
            s, k = s:gsub("^(%-?%d+)(%d%d%d)", "%1,%2")
        until k == 0
        return s
    end

    -- Sells per day: "~21,468" from 100/day up, else one decimal ("~3.4").
    local function FormatSellsPerDay(soldDeci)
        local perDay = soldDeci / 10
        if perDay >= BIG_RATE then
            return "~" .. FormatComma(perDay)
        end
        return "~" .. string.format("%.1f", perDay)
    end

    local function NowTs()
        if type(time) == "function" then
            local ok, t = pcall(time)
            return ok and SafeNum(t, 0) or 0
        end
        return 0
    end

    local function DateHour(fmt)
        if type(date) ~= "function" then
            return nil
        end
        local ok, h = pcall(date, fmt)
        if not ok then
            return nil
        end
        return tonumber(SafeStr(h, nil))
    end

    -- Offset of the player's PC clock from UTC in whole hours, normalised to [-11, +12] and recomputed
    -- on every hover, so daylight-saving switches apply by themselves (WoW's date is os.date).
    local function HourOffset()
        local utcHour, localHour = DateHour("!%H"), DateHour("%H")
        if not utcHour or not localHour then
            return 0
        end
        local offset = (localHour - utcHour) % 24
        if offset > 12 then
            offset = offset - 24
        end
        return offset
    end

    -- ------------------------------------------------------------------------
    -- Data access (Data.lua: ForeverAHTooltip_Data = { v, generatedAt, houseId, items[, med24][, de] })
    -- ------------------------------------------------------------------------
    local function ReadData()
        local d = _G.ForeverAHTooltip_Data
        if type(d) ~= "table" or IsSecretVal(d) or type(d.items) ~= "table" or IsSecretVal(d.items) then
            return nil
        end
        -- med24 / de (v0.3) are optional: absent on older snapshots, validated per item in ReadAux.
        return {
            generatedAt = SafeNum(d.generatedAt, 0) or 0,
            houseId = SafeNum(d.houseId, 0) or 0,
            items = d.items,
            med24 = d.med24,
            de = d.de,
        }
    end

    local function CountItems(items)
        local n = 0
        for _ in pairs(items) do
            n = n + 1
        end
        return n
    end

    -- Every slot through SafeNum: a secret or malformed cell reads as "missing", never as an error.
    local function ReadRow(items, itemID)
        local r = items[itemID] or items[tostring(itemID)]
        if type(r) ~= "table" or IsSecretVal(r) then
            return nil
        end
        return {
            low30 = SafeNum(r[1], nil),
            min = SafeNum(r[2], nil),
            med7 = SafeNum(r[3], nil),
            supply = SafeNum(r[4], 0) or 0,
            soldDeci = SafeNum(r[5], 0) or 0,
            conf = SafeNum(r[6], 0) or 0,
            buyHourUtc = SafeNum(r[7], nil),
            buyPct = SafeNum(r[8], nil),
            sellHourUtc = SafeNum(r[9], nil),
            sellPct = SafeNum(r[10], nil),
            buyPrice = SafeNum(r[11], nil), -- absent on old 10-slot data: the windows then show without a price
            sellPrice = SafeNum(r[12], nil),
        }
    end

    -- Optional v0.3 tables (med24 / de): [itemID] = copper. nil when the table, the item or a usable value is absent.
    local function ReadAux(tbl, itemID)
        if type(tbl) ~= "table" or IsSecretVal(tbl) then
            return nil
        end
        local v = SafeNum(tbl[itemID] or tbl[tostring(itemID)], nil)
        return (v and v > 0) and v or nil
    end

    local function IsStub(data)
        return data == nil or (data.generatedAt or 0) <= 0 or next(data.items) == nil
    end

    -- ------------------------------------------------------------------------
    -- Public price API (other addons): ForeverAHTooltip_Get(item) + the GetAuctionBuyout(item) fallback
    -- ------------------------------------------------------------------------
    -- item = integer itemID, numeric string ("2589") or item link ("|Hitem:2589:...|h[...]|h", "item:2589").
    local function ParseItemID(item)
        if IsSecretVal(item) then
            return nil
        end
        local kind = type(item)
        local id = nil
        if kind == "number" then
            id = item
        elseif kind == "string" then
            id = tonumber(item:match("item:(%d+)")) or tonumber(item:match("^%s*(%d+)%s*$"))
        end
        id = SafeNum(id, nil)
        if not id or not (id > 0) then
            return nil
        end
        return math.floor(id)
    end

    -- A fresh plain table per call, so a caller that mutates it can never corrupt Data.lua. nil = no data
    -- for this item (or no dataset at all). Core prices are copper (0 = none seen); timing slots are nil when absent.
    -- v0.3: med24 / deValue (copper, nil when the snapshot has them for nobody or not for this item) ride along, and an
    -- item with only a disenchant value (unlisted gear) still returns a table: every core price 0, the timing slots nil.
    local function GetPrice(item)
        local itemID = ParseItemID(item)
        if not itemID then
            return nil
        end
        local dataset = ReadData()
        if IsStub(dataset) then
            return nil
        end
        local row = ReadRow(dataset.items, itemID)
        local med24 = ReadAux(dataset.med24, itemID)
        local deValue = ReadAux(dataset.de, itemID)
        if not row and not deValue then
            return nil
        end
        -- A blank row reads as "never listed, never sold" through the field list below.
        row = row or { supply = 0, soldDeci = 0, conf = 0 }
        local demand = DEMAND[row.conf] or DEMAND[0]
        return {
            itemId = itemID,
            low30 = row.low30 or 0, -- the tooltip's "Now" price
            min = row.min or 0, -- the single cheapest listing
            median7d = row.med7 or 0, -- 7d median sold price (0 when none)
            supply = row.supply,
            soldPerDay = row.soldDeci / 10,
            demandConf = demand[1], -- "LOW" | "MED" | "HIGH", the tooltip's Demand label
            generatedAt = dataset.generatedAt, -- Unix time of the snapshot
            ageSeconds = math.max(0, NowTs() - dataset.generatedAt),
            -- Timing slots: hour = UTC hour 0..23 a 3h window opens, or -1 = no hourly pattern (the prices
            -- are then the p25 / p75 buy / sell targets). All nil on 6-slot rows; prices nil on 10-slot rows.
            bestBuyHourUtc = row.buyHourUtc,
            bestBuyPct = row.buyPct,
            bestSellHourUtc = row.sellHourUtc,
            bestSellPct = row.sellPct,
            bestBuyPrice = row.buyPrice,
            bestSellPrice = row.sellPrice,
            med24 = med24, -- 24h median sold price (v0.3 data); nil when absent
            deValue = deValue, -- expected disenchant value net of the AH cut (v0.3 data); nil when absent
        }
    end
    _G.ForeverAHTooltip_Get = GetPrice

    -- Classic cross-addon convention: GetAuctionBuyout(item) = the going buyout in copper, or nil. Only
    -- registered while nobody else has it (Auctionator, TSM, Auctioneer, ...); whoever loads later wins.
    if _G.GetAuctionBuyout == nil then
        _G.GetAuctionBuyout = function(item)
            local price = GetPrice(item)
            if not price then
                return nil
            end
            local buyout = (price.low30 > 0) and price.low30 or price.min
            return (buyout > 0) and math.floor(buyout) or nil
        end
    end

    -- ------------------------------------------------------------------------
    -- Verdicts, formatting
    -- ------------------------------------------------------------------------
    -- INSTANT BUY below the risk-free vendor floor; otherwise the listed/low30 price against the 7d median.
    local function VerdictFor(price, med7, vendorSell)
        if not (price and price > 0) then
            return nil
        end
        if vendorSell and vendorSell > 0 and price < math.floor(vendorSell / VENDOR_CUT) then
            return "INSTANT BUY"
        end
        if not (med7 and med7 > 0) then
            return nil
        end
        local pct = (price - med7) / med7 * 100
        if pct <= -15 then
            return "GREAT BUY"
        elseif pct <= -8 then
            return "GOOD BUY"
        elseif pct < 8 then
            return "FAIR"
        elseif pct <= 20 then
            return "HIGH"
        end
        return "OVERPRICED"
    end

    local function FormatPct(pct, suffix)
        if pct == nil then
            return nil
        end
        local rounded = math.floor(pct + 0.5)
        return "(" .. (rounded >= 0 and "+" or "") .. tostring(rounded) .. "%" .. (suffix or "") .. ")"
    end

    local function FormatVerdict(verdict)
        if not verdict then
            return nil
        end
        return "[" .. (VERDICT_COLORS[verdict] or "") .. verdict .. "|r]"
    end

    local function FormatWindow(startHour, pct, price, tint)
        -- 3-hour window, wraps at midnight (22:00-01:00); pct = % vs the 7d median sold price; ~price = typical sold price.
        -- The tint rides right before the %: FormatMoney ends in |r, which would otherwise wash the % out to the default colour.
        local priced = (price and price > 0) and ("  ~" .. FormatMoney(price) .. " " .. tint) or " "
        return string.format("%02d:00–%02d:00", startHour, (startHour + 3) % 24) .. priced .. FormatPct(pct)
    end

    local function FormatTarget(price, pct, tint)
        -- Sold-only Buy / Sell target (real sales, no 3-hour pattern): "~<price> (<pct>)", the tint re-applied the same way.
        return "~" .. FormatMoney(price) .. " " .. tint .. FormatPct(pct)
    end

    -- Disenchant value (v0.3): "~" because the loot is random. Next to a price - the hovered listing, or Now - the
    -- signed % says whether disenchanting pays more than buying costs (green) or less (grey).
    local function FormatDE(deValue, refPrice, vsLabel)
        if not (deValue and deValue > 0) then
            return nil
        end
        local line = "DE ~" .. FormatMoney(deValue)
        if refPrice and refPrice > 0 then
            local pct = (deValue - refPrice) / refPrice * 100
            line = line .. " " .. ((pct > 0) and EMERALD or MUTED) .. FormatPct(pct, " vs " .. vsLabel) .. "|r"
        end
        return line
    end

    local function FormatAge(generatedAt, now)
        local age = math.max(0, now - (generatedAt or 0))
        if age < 60 then
            return MUTED .. "just now|r"
        elseif age < STALE_AFTER_SEC then
            if age < 3600 then
                return MUTED .. string.format("%dm ago|r", math.floor(age / 60))
            end
            return MUTED .. string.format("%dh ago|r", math.floor(age / 3600))
        elseif age >= 48 * 3600 then
            return AMBER .. string.format("stale %dd|r", math.floor(age / 86400))
        end
        return AMBER .. string.format("stale %dh|r", math.floor(age / 3600))
    end

    local function VendorSellPrice(itemID)
        local sellPrice = nil
        if type(_G.C_Item) == "table" and type(_G.C_Item.GetItemInfo) == "function" then
            local info = SafeCall1(_G.C_Item.GetItemInfo, itemID)
            if type(info) == "table" and not IsSecretVal(info) then
                sellPrice = info.sellPrice
            end
        elseif type(_G.GetItemInfo) == "function" then
            local ok, _, _, _, _, _, _, _, _, _, _, sellArg = pcall(_G.GetItemInfo, itemID) -- 11th return = sellPrice
            if ok then
                sellPrice = sellArg
            end
        end
        local safe = SafeNum(sellPrice, nil)
        return (safe and safe > 0) and safe or nil
    end

    -- ------------------------------------------------------------------------
    -- Tooltip item id + live AH listing price
    -- ------------------------------------------------------------------------
    local function ExtractTooltipItemID(tooltip, data)
        if IsSecretVal(tooltip) or type(tooltip) ~= "table" then
            return nil
        end
        if type(data) == "table" and not IsSecretVal(data) then
            local did = SafeNum(data.id, nil)
            if did and did > 0 then
                return math.floor(did)
            end
        end
        if type(tooltip.GetItem) == "function" then
            local ok, _, link, idArg = pcall(tooltip.GetItem, tooltip)
            if ok then
                local safeID = SafeNum(idArg, nil)
                if safeID and safeID > 0 then
                    return math.floor(safeID)
                end
                local safeLink = SafeStr(link, nil)
                if safeLink then
                    local lid = tonumber(safeLink:match("item:(%d+)"))
                    if lid and lid > 0 then
                        return lid
                    end
                end
            end
        end
        if type(tooltip.GetPrimaryTooltipData) == "function" then
            local ok, td = pcall(tooltip.GetPrimaryTooltipData, tooltip)
            if ok and type(td) == "table" and not IsSecretVal(td) then
                local tid = SafeNum(td.id, nil)
                if tid and tid > 0 then
                    return math.floor(tid)
                end
            end
        end
        return nil
    end

    local function RowMatchesItemID(rowData, itemID)
        if not itemID or itemID <= 0 then
            return true
        end
        local ik = rowData.itemKey
        if type(ik) == "table" and not IsSecretVal(ik) then
            local ikID = SafeNum(ik.itemID, nil)
            if ikID and ikID > 0 and math.floor(ikID) ~= itemID then
                return false
            end
        end
        local rid = SafeNum(rowData.itemID, nil)
        if rid and rid > 0 and math.floor(rid) ~= itemID then
            return false
        end
        return true
    end

    local function UnitPriceFromRowData(rowData, itemID)
        if type(rowData) ~= "table" or IsSecretVal(rowData) then
            return nil
        end
        if not RowMatchesItemID(rowData, itemID) then
            return nil
        end
        local minPrice = SafeNum(rowData.minPrice, nil)
        if minPrice and minPrice > 0 then
            return math.floor(minPrice)
        end
        local unitPrice = SafeNum(rowData.unitPrice, nil)
        if unitPrice and unitPrice > 0 then
            return math.floor(unitPrice)
        end
        local buyout = SafeNum(rowData.buyoutAmount, nil)
        if buyout and buyout > 0 then
            local qty = SafeNum(rowData.quantity, 1) or 1
            qty = (qty > 1) and math.floor(qty) or 1
            return math.max(1, math.floor(buyout / qty + 0.5))
        end
        local price = SafeNum(rowData.price, nil)
        if price and price > 0 then
            -- Blizzard browse rows: a commodity lot carries itemID without itemKey and is priced per unit;
            -- an item listing (itemKey) prices its whole lot.
            local isCommodityRow = rowData.itemKey == nil and rowData.itemID ~= nil
            if isCommodityRow then
                return math.floor(price)
            end
            local qty = SafeNum(rowData.quantity, 1) or 1
            qty = (qty > 1) and math.floor(qty) or 1
            return math.max(1, math.floor(price / qty + 0.5))
        end
        return nil
    end

    local function ReadFrameRowData(frame)
        if type(frame) ~= "table" or IsSecretVal(frame) then
            return nil
        end
        local rd = frame.rowData
        if type(rd) == "table" and not IsSecretVal(rd) then
            return rd
        end
        if type(frame.GetRowData) == "function" then
            local got = SafeCall1(frame.GetRowData, frame)
            if type(got) == "table" and not IsSecretVal(got) then
                return got
            end
        end
        if type(frame.GetElementData) == "function" then
            local got = SafeCall1(frame.GetElementData, frame)
            if type(got) == "table" and not IsSecretVal(got) then
                if type(got.rowData) == "table" and not IsSecretVal(got.rowData) then
                    return got.rowData
                end
                return got
            end
        end
        return nil
    end

    -- Live unit price of the AH listing this tooltip belongs to: the row data of the tooltip owner or
    -- up to 2 of its parents (Blizzard browse / sell rows, Auctionator rows). nil outside the AH.
    local function ExtractHoveredAHUnitPrice(tooltip, itemID)
        if type(tooltip) ~= "table" or IsSecretVal(tooltip) or type(tooltip.GetOwner) ~= "function" then
            return nil
        end
        local cur = SafeCall1(tooltip.GetOwner, tooltip)
        for _ = 1, 3 do
            if type(cur) ~= "table" or IsSecretVal(cur) then
                break
            end
            local rd = ReadFrameRowData(cur)
            if rd then
                local up = UnitPriceFromRowData(rd, itemID)
                if up and up > 0 then
                    return up
                end
            end
            cur = SafeCall1(cur.GetParent, cur)
        end
        return nil
    end

    -- ------------------------------------------------------------------------
    -- Stamp / dedup: one "Forever AH" block per tooltip, whatever fires the post-call twice
    -- ------------------------------------------------------------------------
    local stamped = setmetatable({}, { __mode = "k" })
    local clearHooked = setmetatable({}, { __mode = "k" })

    local function EnsureTooltipClearHooks(tooltip)
        if clearHooked[tooltip] or type(tooltip.HookScript) ~= "function" then
            return
        end
        clearHooked[tooltip] = true
        pcall(tooltip.HookScript, tooltip, "OnTooltipCleared", function(tip)
            stamped[tip] = nil
        end)
        pcall(tooltip.HookScript, tooltip, "OnHide", function(tip)
            stamped[tip] = nil
        end)
    end

    local function HasStampPrefix(text)
        return text:gsub("^|c%x%x%x%x%x%x%x%x", ""):sub(1, #STAMP_PREFIX) == STAMP_PREFIX
    end

    local function IsTooltipAlreadyStamped(tooltip)
        local numLines = nil
        if type(tooltip.NumLines) == "function" then
            local okN, n = pcall(tooltip.NumLines, tooltip)
            numLines = okN and SafeNum(n, nil) or nil
        end
        if numLines and numLines > 0 and type(tooltip.GetName) == "function" then
            local okName, tipName = pcall(tooltip.GetName, tooltip)
            tipName = okName and SafeStr(tipName, nil) or nil
            if tipName and tipName ~= "" then
                for i = 1, numLines do
                    local fs = _G[tipName .. "TextLeft" .. tostring(i)]
                    if fs and type(fs.GetText) == "function" then
                        local okT, txt = pcall(fs.GetText, fs)
                        local safeTxt = okT and SafeStr(txt, nil) or nil
                        if safeTxt and HasStampPrefix(safeTxt) then
                            return true
                        end
                    end
                end
            end
        end
        return stamped[tooltip] == true
    end

    local function AddTipLine(tooltip, left, right)
        right = (right and right ~= "") and right or nil
        if right and type(tooltip.AddDoubleLine) == "function" then
            tooltip:AddDoubleLine(left, right)
            return true
        end
        if type(tooltip.AddLine) == "function" then
            tooltip:AddLine(right and (left .. "  " .. right) or left)
            return true
        end
        if type(tooltip.AddDoubleLine) == "function" then
            tooltip:AddDoubleLine(left, right or "")
            return true
        end
        return false
    end

    -- ------------------------------------------------------------------------
    -- State & chat
    -- ------------------------------------------------------------------------
    local enabled = true
    local timeMode = "local" -- "local" = the player's PC clock (default), "utc" = the raw data hours

    local function Print(msg)
        local line = HEADER_COLOR .. "Forever AH|r " .. tostring(msg)
        if type(_G.DEFAULT_CHAT_FRAME) == "table" and type(_G.DEFAULT_CHAT_FRAME.AddMessage) == "function" then
            _G.DEFAULT_CHAT_FRAME:AddMessage(line)
        else
            print(line)
        end
    end

    local function ModeLabel()
        if timeMode == "utc" then
            return "UTC"
        end
        local offset = HourOffset()
        return string.format("local (UTC%s%d)", offset >= 0 and "+" or "", offset)
    end

    local function StatusLine()
        local data = ReadData()
        local age = "none yet (run Update-Prices.cmd)"
        local count = 0
        if data and not IsStub(data) then
            count = CountItems(data.items)
            age = FormatAge(data.generatedAt, NowTs())
        end
        return string.format("%d items, data %s, times %s, tooltips %s", count, age, ModeLabel(), enabled and "on" or "off")
    end

    -- ------------------------------------------------------------------------
    -- The tooltip block
    -- ------------------------------------------------------------------------
    local function OnItemTooltip(tooltip, data)
        if not enabled or SafeInCombat() then
            return
        end
        if type(tooltip) ~= "table" or IsSecretVal(tooltip) then
            return
        end
        if type(tooltip.IsForbidden) == "function" then
            local okF, forb = pcall(tooltip.IsForbidden, tooltip)
            if okF and (IsSecretVal(forb) or forb == true) then
                return
            end
        end
        if type(tooltip.AddDoubleLine) ~= "function" and type(tooltip.AddLine) ~= "function" then
            return
        end
        EnsureTooltipClearHooks(tooltip)

        local itemID = ExtractTooltipItemID(tooltip, data)
        if not itemID or itemID <= 0 then
            return
        end
        if IsTooltipAlreadyStamped(tooltip) then
            return
        end

        local dataset = ReadData()
        if IsStub(dataset) then
            AddTipLine(tooltip, MUTED .. STUB_NOTICE .. "|r", nil)
            stamped[tooltip] = true
            return
        end

        local row = ReadRow(dataset.items, itemID)
        local deValue = ReadAux(dataset.de, itemID)
        if not row and not deValue then
            return
        end
        local listed = ExtractHoveredAHUnitPrice(tooltip, itemID)
        if not row then
            -- v0.3: gear not in the snapshot (soulbound drop, or newly listed BoE on the AH) still shows its DE value.
            AddTipLine(tooltip, HEADER_COLOR .. "Forever AH|r", FormatDE(deValue, listed, "Listed"))
            stamped[tooltip] = true
            return
        end
        local now = NowTs()
        local vendorSell = VendorSellPrice(itemID)
        local low30 = row.low30
        local min = row.min
        if (not low30 or low30 <= 0) and min and min > 0 then
            low30 = min
        end
        local med7 = (row.med7 and row.med7 > 0) and row.med7 or nil
        local med24 = ReadAux(dataset.med24, itemID)

        -- Line 1: header | the going price (or the hovered AH listing) against the 7d / 24h median sold prices + verdict.
        local refPrice = nil
        local parts = {}
        if listed and listed > 0 then
            refPrice = listed
            parts[#parts + 1] = "Listed " .. FormatMoney(listed)
        elseif low30 and low30 > 0 then
            refPrice = low30
            local going = "Now " .. FormatMoney(low30)
            if min and min > 0 and min < low30 * CHEAPEST_SHOW_RATIO then
                going = going .. " · Cheapest " .. FormatMoney(min)
            end
            parts[#parts + 1] = going
        end
        if med7 and refPrice then
            parts[#parts + 1] = "7d median " .. FormatMoney(med7) .. " " .. FormatPct((refPrice - med7) / med7 * 100)
            if med24 then
                parts[#parts + 1] = "24h " .. FormatMoney(med24)
            end
        elseif refPrice then
            parts[#parts + 1] = "No recent sales"
        end
        local verdict = FormatVerdict(VerdictFor(refPrice, med7, vendorSell))
        if verdict then
            parts[#parts] = parts[#parts] .. " " .. verdict
        end
        local deLine = FormatDE(deValue, refPrice, (listed and listed > 0) and "Listed" or "Now")
        if #parts == 0 then
            if not deLine then
                return
            end
            parts[1], deLine = deLine, nil -- no price of its own: the disenchant value stands in on the header line
        end
        AddTipLine(tooltip, HEADER_COLOR .. "Forever AH|r", table.concat(parts, " · "))

        -- Lines 2 & 3: best buy / sell windows in the player's clock (or UTC), each with its typical sold price
        -- (~price is omitted on old 10-slot data); or, when both hour slots are -1 (real sales, no 3-hour pattern),
        -- the sold-only "Buy around / Sell around" p25 / p75 targets. Both lines are omitted otherwise.
        local hoursOk = row.buyHourUtc and row.sellHourUtc and row.buyHourUtc >= 0 and row.buyHourUtc <= 23
            and row.sellHourUtc >= 0 and row.sellHourUtc <= 23 and row.buyPct and row.sellPct
        if hoursOk then
            local offset = (timeMode == "utc") and 0 or HourOffset()
            local buyStart = (math.floor(row.buyHourUtc) + offset) % 24
            local sellStart = (math.floor(row.sellHourUtc) + offset) % 24
            AddTipLine(tooltip, EMERALD .. "  Best buy: " .. FormatWindow(buyStart, row.buyPct, row.buyPrice, EMERALD) .. "|r")
            AddTipLine(tooltip, HEADER_COLOR .. "  Best sell: " .. FormatWindow(sellStart, row.sellPct, row.sellPrice, HEADER_COLOR) .. "|r")
        elseif row.buyHourUtc == -1 and row.sellHourUtc == -1 and row.buyPct and row.sellPct
            and row.buyPrice and row.buyPrice > 0 and row.sellPrice and row.sellPrice > 0
        then
            AddTipLine(tooltip, EMERALD .. "  Buy around: " .. FormatTarget(row.buyPrice, row.buyPct, EMERALD) .. "|r")
            AddTipLine(tooltip, HEADER_COLOR .. "  Sell around: " .. FormatTarget(row.sellPrice, row.sellPct, HEADER_COLOR) .. "|r")
        end

        if deLine then
            AddTipLine(tooltip, "  " .. deLine)
        end

        -- Last line: supply / demand | data age (amber "stale" once older than 3 hours).
        local demand = DEMAND[row.conf] or DEMAND[0]
        AddTipLine(tooltip,
            "  Supply " .. FormatComma(row.supply) .. " · Sells " .. FormatSellsPerDay(row.soldDeci) .. "/day · Demand " .. demand[2] .. demand[1] .. "|r",
            FormatAge(dataset.generatedAt, now))
        stamped[tooltip] = true
    end

    -- ------------------------------------------------------------------------
    -- Hook install: TooltipDataProcessor post-call (primary, idempotent) or OnTooltipSetItem fallback
    -- ------------------------------------------------------------------------
    local hooked = false

    local function Install()
        if hooked or SafeInCombat() then
            return
        end
        local tdp, enumTbl = _G.TooltipDataProcessor, _G.Enum
        if type(tdp) == "table" and type(tdp.AddTooltipPostCall) == "function"
            and type(enumTbl) == "table" and type(enumTbl.TooltipDataType) == "table"
            and enumTbl.TooltipDataType.Item ~= nil
        then
            if pcall(tdp.AddTooltipPostCall, enumTbl.TooltipDataType.Item, function(tooltip, data)
                pcall(OnItemTooltip, tooltip, data)
            end) then
                hooked = true
            end
        end
        if not hooked then
            hooked = true
            for _, tip in ipairs({ _G.GameTooltip, _G.ItemRefTooltip }) do
                if type(tip) == "table" and not IsSecretVal(tip) and type(tip.HookScript) == "function" then
                    pcall(tip.HookScript, tip, "OnTooltipSetItem", function(self)
                        pcall(OnItemTooltip, self, nil)
                    end)
                end
            end
        end
    end

    -- ------------------------------------------------------------------------
    -- /faht: status · on · off · local · utc
    -- ------------------------------------------------------------------------
    SlashCmdList.FAHT = function(msg)
        local cmd = tostring(msg or ""):lower()
        cmd = cmd:gsub("^%s+", ""):gsub("%s+$", "")
        if cmd == "on" then
            enabled = true
            Print("tooltips on")
        elseif cmd == "off" then
            enabled = false
            Print("tooltips off")
        elseif cmd == "utc" then
            timeMode = "utc"
            Print("buy/sell windows are now shown in UTC")
        elseif cmd == "local" then
            timeMode = "local"
            Print("buy/sell windows are now shown in your PC's clock: " .. ModeLabel())
        elseif cmd ~= "" then
            Print("unknown command '" .. cmd .. "'. Usage: /faht [on|off|local|utc]")
        else
            Print(StatusLine())
        end
    end
    SLASH_FAHT1 = "/faht"

    local eventFrame = CreateFrame("Frame")
    SafeRegisterEvent(eventFrame, "PLAYER_LOGIN")
    eventFrame:SetScript("OnEvent", function(_, event)
        if event ~= "PLAYER_LOGIN" or SafeInCombat() then
            return
        end
        Install()
        Print(StatusLine())
    end)
    Install()
end
