--[[
    Voice addon window, in the same look as ZoneMusic's window.

    Navy glass, gold hairlines, cyan for the selected row. A header with the
    spaced title, an on/off switch and a close button; a side menu with the
    pages, the on/off switch, the text size control and Save; the selected
    page on the right; a footer with the current setup and the volume slider.

    The same file ships with every voice addon. Everything the window needs
    comes through the ctx table the addon builds, so this file never reaches
    into addon locals. Only draw-list primitives and plain widgets are used,
    so the look holds on any ImGui build the client ships.
--]]

require('common');
local imgui = require('imgui');

local voice_ui = {};

-- Palette (0-1 RGBA), the same values ZoneMusic uses.
local C = {
    window  = { 0.047, 0.075, 0.129, 0.93 },
    gold    = { 0.788, 0.643, 0.361, 1.00 },
    cyan    = { 0.435, 0.765, 0.875, 1.00 },
    ivory   = { 0.910, 0.894, 0.847, 1.00 },
    title   = { 0.945, 0.906, 0.800, 1.00 },
    text    = { 0.812, 0.827, 0.863, 1.00 },
    muted   = { 0.541, 0.576, 0.651, 1.00 },
    faint   = { 0.373, 0.408, 0.475, 1.00 },
    track   = { 0.137, 0.169, 0.231, 1.00 },
    coral   = { 0.878, 0.565, 0.478, 1.00 },
    frame   = { 0.000, 0.000, 0.000, 0.35 },
};
voice_ui.colors = C;

-- Window size. S is the player's text size setting (1.0 = 100%); every
-- pixel measurement goes through px() so the rows and panels grow with the
-- text instead of the text spilling out of them.
local S = 1.0;
local function px(n) return n * S; end
voice_ui.px = px;

-- Layout sizes at 100%; apply_scale() recomputes the live values.
local BASE = { header = 40, footer = 64, nav = 190, gap = 14 };
local HEADER_H, FOOTER_H, NAV_W, BOTTOM_GAP;

local function apply_scale(scale)
    S = scale;
    HEADER_H   = px(BASE.header);
    FOOTER_H   = px(BASE.footer);
    NAV_W      = px(BASE.nav);
    BOTTOM_GAP = px(BASE.gap);
end
apply_scale(1.0);

-- ImGui scales text per window, and child panels are windows of their own,
-- so the scale is set on the main window and again on every child.
local fonts_scaled = false;  -- false if this ImGui build can't scale fonts
local function scale_fonts()
    fonts_scaled = (imgui.SetWindowFontScale ~= nil)
        and pcall(imgui.SetWindowFontScale, S) or false;
end

-- Balance tracking so an error mid-frame can still unwind the ImGui stacks
-- instead of tripping an assert and taking the client down with it.
local open_children = 0;
local error_reported = false;

-- Draw-list colors are packed ABGR. Prefer the binding's GetColorU32 (it
-- honors the global style alpha); if this build rejects a table argument,
-- pack the bits ourselves from then on.
local color_mode = nil; -- nil = untested, 'imgui', or 'packed'

local function channel(v)
    v = math.floor(v * 255 + 0.5);
    if (v < 0) then return 0; end
    if (v > 255) then return 255; end
    return v;
end

local function u32(c, alpha)
    local a = c[4] * (alpha or 1);
    if (color_mode ~= 'packed') then
        local ok, value = pcall(imgui.GetColorU32, { c[1], c[2], c[3], a });
        if (ok and type(value) == 'number') then
            color_mode = 'imgui';
            return value;
        end
        color_mode = 'packed';
    end
    return bit.bor(bit.lshift(channel(a), 24), bit.lshift(channel(c[3]), 16),
        bit.lshift(channel(c[2]), 8), channel(c[1]));
end

local function begin_child(id, w, h, padding)
    imgui.PushStyleVar(ImGuiStyleVar_WindowPadding, padding or { 0, 0 });
    imgui.BeginChild(id, { w, h }, ImGuiChildFlags_AlwaysUseWindowPadding or 0);
    imgui.PopStyleVar(1);
    open_children = open_children + 1;
    scale_fonts();
end

local function end_child()
    imgui.EndChild();
    open_children = open_children - 1;
end

-- Current text size in pixels, already including the size setting.
local function font_size()
    local ok, size = pcall(imgui.GetFontSize);
    size = (ok and size) or 13;
    if (not fonts_scaled) then size = size * S; end
    return size;
end

-- Text on the draw list at an arbitrary pixel size; falls back to the
-- default size where the sized AddText overload is missing.
local function text_at(dl, x, y, color, text, size)
    size = size or (not fonts_scaled and font_size() or nil);
    if (size ~= nil) then
        local ok = pcall(function()
            dl:AddText(imgui.GetFont(), size, { x, y }, color, text);
        end);
        if (ok) then return; end
    end
    dl:AddText({ x, y }, color, text);
end

local function text_width(text, size)
    local w = imgui.CalcTextSize(text);
    if (not fonts_scaled) then w = w * S; end
    if (size ~= nil) then
        return w * size / font_size();
    end
    return w;
end

-- No SetMouseCursor anywhere in this file: the game draws its own cursor,
-- and asking ImGui for a hand cursor makes the backend swap it for an OS
-- cursor the game hides, so the pointer vanishes over the window.

-- Left-to-right gradient bar, used for the section rules.
local function fade_line(dl, x1, y, x2, color, thickness)
    dl:AddRectFilledMultiColor({ x1, y }, { x2, y + (thickness or 1) },
        u32(color, 0.55), u32(color, 0.0), u32(color, 0.0), u32(color, 0.55));
end

local function tooltip(text)
    if (imgui.IsItemHovered() and imgui.SetTooltip ~= nil) then
        imgui.SetTooltip(text);
    end
end

-- Pill switch. Returns true when clicked.
local function switch(id, on)
    local x, y = imgui.GetCursorScreenPos();
    local clicked = imgui.InvisibleButton(id, { px(38), px(20) });
    local dl = imgui.GetWindowDrawList();
    dl:AddRectFilled({ x, y }, { x + px(38), y + px(20) },
        on and u32({ 0.184, 0.435, 0.525, 1 }) or u32(C.track), px(10));
    local knob_x = on and (x + px(29)) or (x + px(10));
    dl:AddCircleFilled({ knob_x, y + px(10) }, px(7),
        on and u32({ 0.741, 0.941, 1.0, 1 }) or u32(C.muted), 16);
    return clicked;
end

local function section_rule(dl, x, y, w, label)
    local size = font_size() * 0.85;
    local text = string.upper(label);
    text_at(dl, x, y, u32(C.gold), text, size);
    local tw = text_width(text, size);
    fade_line(dl, x + tw + px(8), y + size * 0.55, x + w, C.gold, 1);
end

local function nav_row(id, label, selected, w)
    local x, y = imgui.GetCursorScreenPos();
    local clicked = imgui.InvisibleButton(id, { w, px(26) });
    local hovered = imgui.IsItemHovered();
    local dl = imgui.GetWindowDrawList();
    if (selected) then
        dl:AddRectFilledMultiColor({ x, y }, { x + w, y + px(26) },
            u32(C.cyan, 0.25), u32(C.cyan, 0.0), u32(C.cyan, 0.0), u32(C.cyan, 0.25));
        dl:AddRectFilled({ x, y }, { x + px(2), y + px(26) }, u32(C.cyan));
    elseif (hovered) then
        dl:AddRectFilled({ x, y }, { x + w, y + px(26) }, u32(C.cyan, 0.08));
    end
    text_at(dl, x + px(12), y + px(6), selected and u32({ 1, 1, 1, 1 }) or u32(C.text), label);
    return clicked;
end

local function flat_button(id, label, w, color)
    local x, y = imgui.GetCursorScreenPos();
    local clicked = imgui.InvisibleButton(id, { w, px(26) });
    local hovered = imgui.IsItemHovered();
    local dl = imgui.GetWindowDrawList();
    dl:AddRectFilled({ x, y }, { x + w, y + px(26) }, u32(color, hovered and 0.28 or 0.14), px(2));
    dl:AddRect({ x, y }, { x + w, y + px(26) }, u32(color, hovered and 0.9 or 0.5), px(2));
    text_at(dl, x + (w - text_width(label)) / 2, y + px(6), u32(C.ivory), label);
    return clicked;
end

------------------------------------------------------------
-- Helpers the addon calls while drawing its pages
------------------------------------------------------------

-- Gold section heading with a fading rule, across the page.
function voice_ui.section(label)
    imgui.Dummy({ 0, px(4) });
    local dl = imgui.GetWindowDrawList();
    local x, y = imgui.GetCursorScreenPos();
    local w = imgui.GetContentRegionAvail();
    imgui.Dummy({ w, px(22) });
    section_rule(dl, x, y + px(6), w, label);
end

-- Muted explanatory text that wraps to the page width.
function voice_ui.help(text)
    imgui.PushStyleColor(ImGuiCol_Text, C.muted);
    imgui.TextWrapped(text);
    imgui.PopStyleColor(1);
end

------------------------------------------------------------
-- Header (title + on/off + close)
------------------------------------------------------------
local function draw_header(ctx, wx, wy, ww)
    local dl = imgui.GetWindowDrawList();
    dl:AddRectFilledMultiColor({ wx, wy }, { wx + ww, wy + HEADER_H },
        u32(C.gold, 0.22), u32(C.gold, 0.0), u32(C.gold, 0.0), u32(C.gold, 0.22));
    dl:AddLine({ wx, wy + HEADER_H }, { wx + ww, wy + HEADER_H }, u32(C.gold, 0.4), 1);
    text_at(dl, wx + px(16), wy + px(11), u32(C.title), ctx.title, font_size() * 1.15);

    -- Master switch next to the title: one click turns the addon off or
    -- back on from any page.
    local enabled = ctx.enabled();
    local sx = wx + px(16) + text_width(ctx.title, font_size() * 1.15) + px(18);
    imgui.SetCursorScreenPos({ sx, wy + px(10) });
    if (switch('##' .. ctx.id .. '_master', enabled)) then
        ctx.set_enabled(not enabled);
    end
    tooltip(enabled and (ctx.name .. ' is on. Click to turn it off.')
        or (ctx.name .. ' is off. Click to turn it back on.'));
    text_at(dl, sx + px(46), wy + px(14), enabled and u32(C.cyan) or u32(C.coral),
        enabled and 'ON' or 'OFF', font_size() * 0.85);

    if (ctx.subtitle ~= nil) then
        text_at(dl, sx + px(80), wy + px(14), u32(C.muted), ctx.subtitle, font_size() * 0.85);
    end

    -- Close button, far right.
    local cx = wx + ww - px(34);
    imgui.SetCursorScreenPos({ cx, wy + px(8) });
    if (imgui.InvisibleButton('##' .. ctx.id .. '_close', { px(24), px(24) })) then
        ctx.is_open[1] = false;
    end
    local col = imgui.IsItemHovered() and u32(C.ivory) or u32(C.muted);
    dl:AddLine({ cx + px(7), wy + px(15) }, { cx + px(17), wy + px(25) }, col, 1.5);
    dl:AddLine({ cx + px(17), wy + px(15) }, { cx + px(7), wy + px(25) }, col, 1.5);
end

------------------------------------------------------------
-- Side menu (pages, on/off, text size, save)
------------------------------------------------------------
local function draw_nav(ctx, h)
    begin_child('##' .. ctx.id .. '_nav', NAV_W, h, { px(10), px(12) });
    local nw = imgui.GetContentRegionAvail();
    local dl = imgui.GetWindowDrawList();

    local sx, sy = imgui.GetCursorScreenPos();
    imgui.Dummy({ nw, px(22) });
    section_rule(dl, sx + px(2), sy + px(6), nw - px(2), 'Settings');
    local page = ctx.get_page();
    for i, label in ipairs(ctx.pages) do
        if (nav_row('##' .. ctx.id .. '_page' .. i, label, page == i - 1, nw)) then
            ctx.set_page(i - 1);
        end
    end

    imgui.Dummy({ 0, px(12) });
    local lx, ly = imgui.GetCursorScreenPos();
    imgui.Dummy({ nw, px(22) });
    section_rule(dl, lx + px(2), ly + px(6), nw - px(2), ctx.name);
    local enabled = ctx.enabled();
    local rx, ry = imgui.GetCursorScreenPos();
    if (switch('##' .. ctx.id .. '_master_nav', enabled)) then
        ctx.set_enabled(not enabled);
    end
    tooltip(enabled and ('Turn ' .. ctx.name .. ' off') or ('Turn ' .. ctx.name .. ' back on'));
    text_at(dl, rx + px(48), ry + px(3), enabled and u32(C.text) or u32(C.coral),
        enabled and 'On' or 'Off');
    imgui.Dummy({ 0, px(2) });
    local cx, cy = imgui.GetCursorScreenPos();
    imgui.Dummy({ nw, px(16) });
    text_at(dl, cx, cy, u32(C.faint), 'Saved for this character', font_size() * 0.8);
    imgui.Dummy({ 0, px(4) });

    -- Text size: scales the whole window. Saved for this character as soon
    -- as it changes.
    imgui.Dummy({ 0, px(6) });
    local tx, ty = imgui.GetCursorScreenPos();
    imgui.Dummy({ nw, px(22) });
    section_rule(dl, tx + px(2), ty + px(6), nw - px(2), 'Text size');
    local lim = ctx.ui_scale_limits;
    local pct = math.floor(S * 100 + 0.5);
    local bw = px(34);
    local bx, by = imgui.GetCursorScreenPos();
    if (flat_button('##' .. ctx.id .. '_text_smaller', '-', bw, pct > lim.min and C.cyan or C.faint)) then
        ctx.set_ui_scale(pct - lim.step);
    end
    tooltip('Smaller text');
    local label = string.format('%d%%', pct);
    text_at(dl, bx + (nw - text_width(label)) / 2, by + px(6), u32(C.ivory), label);
    imgui.SetCursorScreenPos({ bx + nw - bw, by });
    if (flat_button('##' .. ctx.id .. '_text_larger', '+', bw, pct < lim.max and C.cyan or C.faint)) then
        ctx.set_ui_scale(pct + lim.step);
    end
    tooltip('Larger text');
    imgui.Dummy({ 0, px(8) });

    if (flat_button('##' .. ctx.id .. '_save', 'Save settings', nw, C.gold)) then ctx.save(); end
    end_child();
end

------------------------------------------------------------
-- Footer (current setup + volume)
------------------------------------------------------------
local function draw_footer(ctx, wx, wy, ww, wh)
    local dl = imgui.GetWindowDrawList();
    local fy = wy + wh - FOOTER_H;
    dl:AddRectFilledMultiColor({ wx, fy }, { wx + ww, wy + wh },
        u32(C.gold, 0.0), u32(C.gold, 0.0), u32(C.gold, 0.12), u32(C.gold, 0.12));
    dl:AddLine({ wx, fy }, { wx + ww, fy }, u32(C.gold, 0.4), 1);

    local pad = px(18);
    local vol_w = px(160);
    local vx = wx + ww - pad - vol_w;
    local vcy = fy + FOOTER_H / 2;

    -- Left: the current setup, clipped so it never runs under the volume.
    local kicker, name = ctx.status();
    local lx = wx + pad;
    dl:PushClipRect({ lx, fy }, { vx - px(48), fy + FOOTER_H }, true);
    text_at(dl, lx, fy + px(13), u32(C.gold), kicker or '', font_size() * 0.8);
    text_at(dl, lx, fy + px(31), u32(C.title), name or '');
    dl:PopClipRect();

    -- Right: volume.
    text_at(dl, vx - px(36), vcy - px(6), u32(C.muted), 'VOL', font_size() * 0.85);
    imgui.SetCursorScreenPos({ vx, vcy - px(11) });
    imgui.SetNextItemWidth(vol_w);
    if (imgui.SliderInt('##' .. ctx.id .. '_vol', ctx.volume, 0, 100, '%d%%')) then
        ctx.set_volume(ctx.volume[1]);
    end
end

------------------------------------------------------------
-- Theme push/pop
------------------------------------------------------------
local THEME_COLORS = {
    { 'ImGuiCol_WindowBg',         C.window },
    { 'ImGuiCol_ChildBg',          { 0, 0, 0, 0 } },
    { 'ImGuiCol_PopupBg',          { 0.047, 0.075, 0.129, 0.98 } },
    { 'ImGuiCol_Border',           { 0.788, 0.643, 0.361, 0.55 } },
    { 'ImGuiCol_Text',             C.ivory },
    { 'ImGuiCol_TextDisabled',     C.muted },
    { 'ImGuiCol_FrameBg',          C.frame },
    { 'ImGuiCol_FrameBgHovered',   { 0.435, 0.765, 0.875, 0.12 } },
    { 'ImGuiCol_FrameBgActive',    { 0.435, 0.765, 0.875, 0.20 } },
    { 'ImGuiCol_Button',           { 0.435, 0.765, 0.875, 0.14 } },
    { 'ImGuiCol_ButtonHovered',    { 0.435, 0.765, 0.875, 0.28 } },
    { 'ImGuiCol_ButtonActive',     { 0.435, 0.765, 0.875, 0.40 } },
    { 'ImGuiCol_CheckMark',        C.cyan },
    { 'ImGuiCol_SliderGrab',       C.gold },
    { 'ImGuiCol_SliderGrabActive', C.title },
    { 'ImGuiCol_Header',           { 0.435, 0.765, 0.875, 0.18 } },
    { 'ImGuiCol_HeaderHovered',    { 0.435, 0.765, 0.875, 0.28 } },
    { 'ImGuiCol_HeaderActive',     { 0.435, 0.765, 0.875, 0.36 } },
    { 'ImGuiCol_Separator',        { 0.788, 0.643, 0.361, 0.30 } },
    { 'ImGuiCol_ScrollbarBg',      { 0, 0, 0, 0 } },
    { 'ImGuiCol_ScrollbarGrab',    { 0.788, 0.643, 0.361, 0.30 } },
};
local THEME_VARS = {
    { 'ImGuiStyleVar_WindowPadding',  { 0, 0 } },
    { 'ImGuiStyleVar_WindowRounding', 6 },
    { 'ImGuiStyleVar_ChildRounding',  0 },
    { 'ImGuiStyleVar_FrameRounding',  3 },
    { 'ImGuiStyleVar_FramePadding',   { 8, 5 } },
    { 'ImGuiStyleVar_ItemSpacing',    { 8, 6 } },
    { 'ImGuiStyleVar_ScrollbarSize',  8, 'scaled' },
};

local function push_theme()
    local colors, vars = 0, 0;
    for _, entry in ipairs(THEME_COLORS) do
        local idx = _G[entry[1]];
        if (idx ~= nil) then
            imgui.PushStyleColor(idx, entry[2]);
            colors = colors + 1;
        end
    end
    for _, entry in ipairs(THEME_VARS) do
        local idx = _G[entry[1]];
        if (idx ~= nil) then
            -- Sizes follow the text size setting; ImGui's own widgets on the
            -- pages need roomier padding when the text is larger.
            local v = entry[2];
            if (type(v) == 'table') then
                v = { px(v[1]), px(v[2]) };
            elseif (entry[3] == 'scaled') then
                v = px(v);
            end
            imgui.PushStyleVar(idx, v);
            vars = vars + 1;
        end
    end
    return colors, vars;
end

------------------------------------------------------------
-- Entry point
------------------------------------------------------------
local function draw_window(ctx)
    local wx, wy = imgui.GetWindowPos();
    local ww, wh = imgui.GetWindowSize();

    draw_header(ctx, wx, wy, ww);

    local body_y = wy + HEADER_H + 1;
    local body_h = wh - HEADER_H - FOOTER_H - 2;
    imgui.SetCursorScreenPos({ wx, body_y });
    draw_nav(ctx, body_h);

    imgui.SetCursorScreenPos({ wx + NAV_W, body_y });
    begin_child('##' .. ctx.id .. '_page_body', ww - NAV_W, body_h, { px(22), px(16) });
    local cw = imgui.GetContentRegionAvail();
    imgui.PushItemWidth(-1);
    local ok, err = pcall(ctx.draw_page, ctx.get_page(), cw);
    imgui.PopItemWidth();
    imgui.Dummy({ 0, BOTTOM_GAP });
    end_child();
    imgui.GetWindowDrawList():AddLine({ wx + NAV_W, body_y }, { wx + NAV_W, body_y + body_h }, u32(C.gold, 0.25), 1);
    if (not ok) then error(err, 0); end

    draw_footer(ctx, wx, wy, ww, wh);
end

--[[
    ctx fields:
      id, name, title, subtitle (optional)
      is_open                   ImGui bool table
      pages                     list of page labels
      get_page(), set_page(i)   zero-based page index
      draw_page(i, width)       draws page i with plain widgets
      enabled(), set_enabled(on)
      ui_scale()                text size in percent
      set_ui_scale(percent), ui_scale_limits = { min, max, step }
      volume                    ImGui int table, 0-100
      set_volume(percent)
      status()                  returns footer kicker, footer text
      save()
--]]
function voice_ui.render(ctx)
    local pct = tonumber(ctx.ui_scale()) or 100;
    apply_scale(math.max(0.5, math.min(3.0, pct / 100)));

    local colors, vars = push_theme();
    imgui.SetNextWindowSize({ px(820), px(540) }, ImGuiCond_FirstUseEver or ImGuiCond_Once);
    if (imgui.SetNextWindowSizeConstraints ~= nil) then
        imgui.SetNextWindowSizeConstraints({ px(680), px(440) }, { 8000, 8000 });
    end
    local flags = bit.bor(ImGuiWindowFlags_NoTitleBar, ImGuiWindowFlags_NoCollapse,
        ImGuiWindowFlags_NoScrollbar, ImGuiWindowFlags_NoScrollWithMouse or 0);

    open_children = 0;
    if (imgui.Begin(ctx.name .. '##' .. ctx.id .. '_crystal', ctx.is_open, flags)) then
        scale_fonts();
        local ok, err = pcall(draw_window, ctx);
        if (not ok) then
            -- Unwind anything the failed frame left open so ImGui stays sane.
            while (open_children > 0) do
                imgui.EndChild();
                open_children = open_children - 1;
            end
            if (not error_reported) then
                error_reported = true;
                print(string.format('[%s] Window error: %s', ctx.name, tostring(err)));
            end
        end
    end
    imgui.End();
    imgui.PopStyleVar(vars);
    imgui.PopStyleColor(colors);
end

return voice_ui;
