--GregorioTeX Syllable Lua support file.
--
--Copyright (C) 2015-2026 The Gregorio Project (see CONTRIBUTORS.md)
--
--This file is part of Gregorio.
--
--Gregorio is free software: you can redistribute it and/or modify
--it under the terms of the GNU General Public License as published by
--the Free Software Foundation, either version 3 of the License, or
--(at your option) any later version.
--
--Gregorio is distributed in the hope that it will be useful,
--but WITHOUT ANY WARRANTY; without even the implied warranty of
--MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
--GNU General Public License for more details.
--
--You should have received a copy of the GNU General Public License
--along with Gregorio.  If not, see <http://www.gnu.org/licenses/>.

-- This file contains Lua functions to support spacing of syllables.

-- GREGORIO_VERSION 6.2.0

local err = gregoriotex.module.err
local warn = gregoriotex.module.warn
local info = gregoriotex.module.info
local log = gregoriotex.module.log
local debugmessage = gregoriotex.module.debugmessage

local has_attribute = node.has_attribute
local hlist = node.id('hlist')
local glue = node.id('glue')
local kern = node.id('kern')
local temp = node.id('temp')
local disc = node.id('disc')
local glyph = node.id('glyph')
local whatsit = node.id('whatsit')
local penalty = node.id('penalty')
local local_par = node.id('local_par')

local syllable_id_attr = luatexbase.attributes['gre@attr@syllable@id']

local part_attr = luatexbase.attributes['gre@attr@part']
local part_lyrics = 4
local part_nabc = 7
local part_blnabc = 8
local part_notes = 10
local part_penalty = 11
-- the part of extra verse n is part_lyric_verse_base + n
local part_lyric_verse_base = gregoriotex.part_lyric_verse_base

local note_type_attr = luatexbase.attributes['gre@attr@note@type']
local note_type_mora = 1
local note_type_bar = 2
local note_type_custos = 3

local alteration_type_attr = luatexbase.attributes['gre@attr@alteration@type']

local skip_type_attr = luatexbase.attributes['gre@attr@skip@type']
local skip_type_syllablefinal = 1
local skip_type_before_text = 2
local skip_type_text_notes = 3
local skip_type_after_notes = 4
local skip_type_clearsyllable = 5

--- Possible values of syllables[sid].dash
local dash_maybedash = 1
local dash_hasdash = 2
local dash_endofword = 3
local dash_forced = 5

-- Functions for manipulating glue, which we just store as a 3-tuple
-- {width, stretch, shrink} in sp.

--- Convert glue to a string.
--- @param g table The glue to be converted
--- @return string Human-readable string representation of g.
local function glue_to_string(g)
  if g == nil then
    return 'nil'
  elseif type(g) == 'number' then
    return string.format('%.5fpt', g/2^16)
  else
    if type(g) == 'userdata' then -- glue or glue_spec node
      g = {g.width, g.stretch, g.shrink}
    end
    local s = string.format('%.5fpt', g[1]/2^16)
    if g[2] ~= 0 then s = s .. string.format(' plus %.5fpt', g[2]/2^16) end
    if g[3] ~= 0 then s = s .. string.format(' minus %.5fpt', g[3]/2^16) end
    return s
  end
end

--- Convert a string to glue.
--- @param s string The string to be converted, e.g., "1pt plus 2pt minus 3pt"
--- @return table The glue represented by s.
local function string_to_glue(s)
  local stretch = 0
  local shrink = 0
  local i, j
  i, j = string.find(s, 'minus', 1, true)
  if i ~= nil then
    shrink = tex.sp(s:sub(j+1))
    s = s:sub(1, i-1)
  end
  i, j = string.find(s, 'plus', 1, true)
  if i ~= nil then
    stretch = tex.sp(s:sub(j+1))
    s = s:sub(1, i-1)
  end
  local width = tex.sp(s)
  return {width, stretch, shrink}
end

--- Convert a dimen to glue.
--- @param dimen number A dimension, in sp.
--- @return table The glue equivalent to dimen, with no stretch or shrink.
local function dimen_to_glue(dimen)
  return {dimen, 0, 0}
end

--- Find the maximum of two glues.
--- @param a table A glue.
--- @param b table Another glue.
--- @return table The greater of a and b. If the natural widths are equal, return a.
local function glue_max(a, b)
  if type(a) == 'number' then a = dimen_to_glue(a) end
  if type(b) == 'number' then b = dimen_to_glue(b) end
  if a[1] > b[1] then return a else return b end
end

--- Find the sum of two glues.
--- @param a table A glue.
--- @param b table Another glue.
--- @return table The sum of a and b.
local function glue_add(a, b)
  if type(a) == 'number' then a = dimen_to_glue(a) end
  if type(b) == 'number' then b = dimen_to_glue(b) end
  return {a[1]+b[1], a[2]+b[2], a[3]+b[3]}
end

--- Get a dimen which is defined as a macro \gre@space@dimen@...
--- @param name The name of the dimen.
--- @return number The value of the dimen, in sp.
local function get_space_dimen(name)
  return tex.sp(token.get_macro('gre@space@dimen@'..name))
end

--- Get a skip which is defined as a macro \gre@space@dimen@...
--- @param name The name of the dimen.
--- @return table The value of the skip, as a tuple.
local function get_space_skip(name)
  return string_to_glue(token.get_macro('gre@space@skip@'..name))
end

-- Miscellaneous helper functions

--- Insert one node list into another.
--- @param head node The head of the list to insert into.
--- @param where node The node after which newhead will be inserted.
--- @param newhead node The head of the list to insert.
--- @param newtail node The tail of the list to insert.
--- @return node The head of the new list.
--- @return node The new insertion point.
local function insert_list_after(head, where, newhead, newtail)
  if head == nil then
    return newhead, newtail
  elseif newhead == nil then
    return head, where
  else
    local rest = where.next
    where.next = newhead
    newhead.prev = where
    if rest ~= nil then
      newtail.next = rest
      rest.prev = newtail
    end
    return head, newtail
  end
end

--- Apply ligaturing and kerning to a node list.
--- @param head node The head of the list to be processed.
--- @return node The head of the processed list.
local function shaping(head)
  head = node.ligaturing(head)
  head = node.kerning(head)
  -- Under luaotfload, ligaturing and kerning are done inside the following
  if nodes ~= nil and nodes.simple_font_handler ~= nil then
    head = nodes.simple_font_handler(head)
  end
  return head
end

--- Test whether a node is a note.
--- @param n node The node to test.
--- @return bool Whether it is a note.
local function node_is_note(n)
  return (n ~= nil and
          has_attribute(n, part_attr, part_attr_notes) and
          n.id == hlist and n.width > 0)
end

-- Table for storing information about syllables that is impossible or
-- inconvenient to recover from node attributes.
local syllables = {}
gregoriotex.syllables = syllables

--- Return the data structure for the current syllable.
--- @return table The syllable.
local function current_syllable()
  local sid = tex.getattribute(syllable_id_attr)
  if syllables[sid] == nil then syllables[sid] = {} end
  return syllables[sid]
end

-- In the functions below, cur is the table of one syllable, i.e. an entry
-- of syllables.  Each verse has four fields: text (the verse's box),
-- raw_text, dash and is_merged.  For the first verse, they are stored
-- directly in cur (cur.text, cur.dash, etc.), next to the fields that
-- describe the whole syllable (sid, type, etc.).  For each extra verse
-- (verse >= 2), they are stored in cur.verses[verse] (cur.verses[2].text,
-- etc.).  verse_table(cur, verse) returns the right table in both cases, so
-- that spacing, hyphenation and rewriting can handle every verse alike.

--- The table holding a given verse of a syllable, or nil if the
--- syllable has no such verse.
--- @param cur table A syllable.
--- @param verse number The verse.
--- @return table|nil
local function verse_table(cur, verse)
  if verse == 1 then return cur end
  return cur.verses and cur.verses[verse]
end

--- Same as verse_table, but creates the table if needed.
local function verse_store(cur, verse)
  if verse == 1 then return cur end
  cur.verses = cur.verses or {}
  cur.verses[verse] = cur.verses[verse] or {}
  return cur.verses[verse]
end

--- The node whose head and width hold a verse's glyphs: the text box
--- itself for verse 1, or the box nested in the zero-width box of verses 2+
--- (\hbox to 0pt{\kern...\hbox{...}\hss}).
--- @param cur table A syllable.
--- @param verse number The verse.
--- @return node|nil
local function verse_content_node(cur, verse)
  local box = (verse_table(cur, verse) or {}).text
  if box == nil or verse == 1 then return box end
  for m in node.traverse(box.head) do
    if m.id == hlist then return m end
  end
  return nil
end

--- The deepest verse of a syllable (1 if it has no extra verses).
local function num_verses(cur)
  local n = 1
  if cur.verses ~= nil then
    for verse in pairs(cur.verses) do
      if verse > n then n = verse end
    end
  end
  return n
end

--- The deepest verse in the whole score.
local function max_verse()
  local m = 1
  for _, cur in pairs(syllables) do
    m = math.max(m, num_verses(cur))
  end
  return m
end

--- Record the dash state of an extra verse of the current
--- syllable; called by \gre@typesetstackedverse.  A forced hyphen wins over
--- an end of word, as for the first verse.
--- @param verse number The verse (2 for the first extra verse).
--- @param end_of_word number 1 if this line ends a word here, else 0.
--- @param forced number 1 if this verse has a forced hyphen, else 0.
local function set_lyric_verse_dash(verse, end_of_word, forced)
  local dash = dash_maybedash
  if end_of_word == 1 then dash = dash_endofword end
  if forced == 1 then dash = dash_forced end
  verse_store(current_syllable(), verse).dash = dash
end

--- Save information about syllables that is impossible or
--- inconvenient to recover from node attributes.
--- @param type string Type of syllable ('bar' or 'note')
--- @param end_of_word int Whether the syllable ends a word (1) or not (0)
local function save_syllable_info(type, end_of_word)
  local sid = tex.getattribute(syllable_id_attr)
  if syllables[sid] == nil then syllables[sid] = {} end
  local cur = syllables[sid]
  cur.sid = sid
  cur.type = type
  cur.font = font.current()
  cur.in_disc = tonumber(token.get_macro('gre@insidediscretionary')) > 0
  cur.in_euouae = gregoriotex.get_if('gre@in@euouae')
  cur.end_of_word = end_of_word > 0
  settings = {}
  --- If these settings are changed mid-syllable, they do not affect the current syllable.
  settings.syllablerewriting = gregoriotex.get_if('gre@rewritesyllables')
  settings.showlyrics = gregoriotex.get_if('gre@showlyrics')
  settings.eolshiftsenabled = gregoriotex.get_if('gre@eolshiftsenabled')
  settings.newbarspacing = gregoriotex.get_if('gre@newbarspacing')
  settings.intersyllablespacestretchhyphen = get_space_skip('intersyllablespacestretchhyphen')
  settings.maximumspacewithoutdash = get_space_dimen('maximumspacewithoutdash')
  settings.alterationadjustmentbar = get_space_dimen('alterationadjustmentbar')
  settings.interwordspacenotes_alteration = get_space_skip('interwordspacenotes@alteration')
  settings.intersyllablespacenotes = get_space_dimen('intersyllablespacenotes')
  settings.intersyllablespacenotes_alteration = get_space_dimen('intersyllablespacenotes@alteration')
  settings.notebarspace = get_space_skip('notebarspace')
  settings.nabcintersyllablemingap = get_space_dimen('nabcintersyllablemingap')
  if cur.in_euouae then
    settings.interwordspacetext = get_space_skip('interwordspacetext@euouae')
    settings.interwordspacetext_bars = get_space_dimen('interwordspacetext@bars@euouae')
    settings.interwordspacetext_bars_notext = get_space_dimen('interwordspacetext@bars@notext@euouae')
    settings.interwordspacenotes = get_space_skip('interwordspacenotes@euouae')
  else
    settings.interwordspacetext = get_space_skip('interwordspacetext')
    settings.interwordspacetext_bars = get_space_dimen('interwordspacetext@bars')
    settings.interwordspacetext_bars_notext = get_space_dimen('interwordspacetext@bars@notext')
    settings.interwordspacenotes = get_space_skip('interwordspacenotes')
  end
  if settings.newbarspacing then
    settings.bar_rubber = get_space_skip('bar@rubber')
    settings.maxbaroffsettextleft = get_space_dimen('maxbaroffsettextleft')
    settings.maxbaroffsettextright = get_space_dimen('maxbaroffsettextright')
    settings.maxbaroffsettextleft_eol = get_space_dimen('maxbaroffsettextleft@eol')
    settings.maxbaroffsettextright_eol = get_space_dimen('maxbaroffsettextright@eol')
    settings.maxbaroffsettextleft_nobar = get_space_dimen('maxbaroffsettextleft@nobar')
    settings.maxbaroffsettextright_nobar = get_space_dimen('maxbaroffsettextright@nobar')
  else
    settings.textbartextspace = get_space_skip('textbartextspace')
  end
  cur.settings = settings
end

--- Save settings after expanding the text and notes of a syllable.
--- If these settings are changed mid-syllable, they do affect the current syllable.
local function save_post_syllable()
  local sid = tex.getattribute(syllable_id_attr)
  local settings = syllables[sid].settings
  settings.shiftaftermora = tex.count['gre@count@shiftaftermora']
  settings.moraadjustment = get_space_skip('moraadjustment')
  settings.moraadjustmentbar = get_space_skip('moraadjustmentbar')
end
  
--- Save syllable text before ligaturing and kerning happens. This
--- is needed later during syllable rewriting.
--- @param head node The syllable text.
local function save_syllable_texts(head)
  local part = tex.getattribute(part_attr)
  local verse
  if part == part_lyrics then
    verse = 1
  elseif part ~= nil and part > part_lyric_verse_base + 1 then
    -- this is also called for the outer box of an extra verse,
    -- recognized by the inner box (which holds the text) it contains
    for m in node.traverse(head) do
      if m.id == hlist then return end
    end
    verse = part - part_lyric_verse_base
  else
    return
  end
  local sid = tex.getattribute(syllable_id_attr)
  local cur = head
  while cur ~= nil and cur.id == temp do cur = cur.next end
  if syllables[sid] == nil then syllables[sid] = {} end
  verse_store(syllables[sid], verse).raw_text = node.copy_list(cur)
end

--- Free all information saved about syllables.
local function free_syllables()
  for sid, syl in pairs(syllables) do
    node.flush_list(syl.raw_text)
    if syl.verses ~= nil then
      for _, cl in pairs(syl.verses) do
        node.flush_list(cl.raw_text)
      end
    end
    syllables[sid] = nil
  end
end

--- Find nodes corresponding to various parts of syllables and store them in a
--- data structure more convenient for downstream processing.
--- @param head node The head of the list to be processed.
--- @return node The head of the processed list.
local function scan_syllables(head)
  for _, cur in pairs(syllables) do
    cur.first_note = nil
    cur.nabc = nil
    cur.blnabc = nil
    if cur.verses ~= nil then
      for _, cl in pairs(cur.verses) do
        cl.text = nil
      end
    end
  end
  local custos_width, prev_sid
  local function visit(head)
    for n in node.traverse(head) do
      if n.id == disc then
        -- Recurse into all three parts of a discretionary node.
        local save_prev_sid = prev_sid
        visit(n.pre)
        visit(n.post)
        prev_sid = save_prev_sid
        visit(n.replace)
      elseif n.id == local_par then
        custos_width = n.box_right_width
      else
        local sid = has_attribute(n, syllable_id_attr)
        local part = has_attribute(n, part_attr)
        local skip_type = has_attribute(n, skip_type_attr)
        if sid ~= nil and syllables[sid] ~= nil then
          local cur = syllables[sid]
          -- Record first and last node
          if part ~= nil or skip_type ~= nil then
            if cur.first == nil then
              cur.first = n
            end
          end
          cur.last = n
          if part == part_lyrics then
            if cur.text ~= nil then
              err(' syllable %d has more than one text node', sid)
            end
            cur.text = n
            -- Since every syllable is guaranteed to have exactly one text node,
            -- do some other bookkeeping here
            cur.prev_sid = prev_sid
            if prev_sid ~= nil then syllables[prev_sid].next_sid = sid end
            cur.custos_width = custos_width
            prev_sid = sid
          elseif part == part_notes then
            if cur.first_note == nil then
              cur.first_note = n
            end
            cur.last_note = n
          elseif part == part_nabc then
            -- Zero-width box holding the NABC neumes of voice 1 (above the
            -- staff); emitted once per syllable at its first glyph.
            cur.nabc = n
          elseif part == part_blnabc then
            -- Same, for voice 2 (below the staff).
            cur.blnabc = n
          elseif part ~= nil and part >= part_lyric_verse_base + 2 then
            verse_store(cur, part - part_lyric_verse_base).text = n
          elseif skip_type == skip_type_before_text then
            cur.before_text_skip = n
          elseif skip_type == skip_type_text_notes then
            cur.text_notes_skip = n
          elseif skip_type == skip_type_after_notes then
            cur.after_notes_skip = n
          elseif skip_type == skip_type_syllablefinal then
            cur.syllablefinalskip = n
          elseif skip_type == skip_type_clearsyllable then
            cur.clearsyllable = n
          elseif n.id == penalty and n.penalty <= -10000 then
            -- Forced line break, which occurs within the notes
            cur.penalty = n
            cur.forced_line_break = true
          elseif part == part_penalty and not cur.forced_line_break then
            -- Ordinary end-of-syllable break
            cur.penalty = n
          end
        
          -- Sometimes we want the first or last note not including
          -- spaces or any zero-width material, e.g., the zero-width
          -- boxes used in debugging. If there are no such notes, let
          -- both be the first node.
          local n = cur.last_note
          while n ~= cur.first_note and (n.id ~= hlist or n.width == 0) do
            n = n.prev
          end
          cur.last_note_not_space = n
          local n = cur.first_note
          while n ~= cur.last_note_not_space and (n.id ~= hlist or n.width == 0) do
            n = n.next
          end
          cur.first_note_not_space = n
        end
      end
    end
  end
  visit(head)
end

--- Calculate how much the beginning of a syllable's notes should be
--- effectively moved right by when it starts with an alteration.
--- @param cur node The syllable to compute the shift for.
local function calculate_alteration_shift(cur)
  -- Skip over kerns and zero-width boxes (which are used both for debugging and for holes).
  local n = cur.first_note_not_space
  if has_attribute(n, alteration_type_attr) then
    -- Now look for a note, because a lone accidental doesn't get the alteration shift
    while n ~= cur.last_note.next and (not node_is_note(n) or has_attribute(n, alteration_type_attr)) do
      n = n.next
    end
    if n ~= cur.last_note.next then
      local adj = cur.settings.alterationadjustmentbar
      debugmessage('syllablespacing', 'alteration adjustment for syllable %d: %fpt', cur.sid, adj/2^16)
      cur.alteration_shift = adj
    end
  end
end

--- Calculate how much the end of a syllable's notes should be effectively moved left by
--- when it ends with a punctum mora.
--- @param cur node The syllable to compute the shift for.
--- @param next node The next syllable.
local function calculate_punctum_mora_shift(cur, next)
  debugmessage('syllablespacing', 'calculating punctum mora shift for syllable %d', cur.sid)
  -- Skip various things at the end of the notes. Zero-width boxes are used during debugging.
  local n = cur.last_note_not_space
  -- Look for final punctum mora and measure it (including preceding spacebeforesigns).
  local has_mora = false
  while n.next ~= cur.first_note and has_attribute(n, note_type_attr, note_type_mora) do
    n = n.prev
    has_mora = true
  end
  if has_mora then
    local mora_shift = dimen_to_glue(0)
    local mora_width = node.dimensions(n.next, cur.last_note.next)
    debugmessage('syllablespacing', 'mora width: %fpt', mora_width/2^16)
    local code = cur.settings.shiftaftermora
    if next ~= nil and next.type == 'bar' then
      if (code == 2 and next.text.width == 0 -- barsnotextonly
          or code == 3 -- barsonly
          or code == 5 -- always
      ) then
        mora_shift = glue_add(-mora_width, cur.settings.moraadjustmentbar)
        debugmessage('syllablespacing', 'mora adjustment before bar: %fpt', cur.settings.moraadjustmentbar[1]/2^16)
      end
    elseif next ~= nil and next.type == 'note' then
      if code > 3 then
        mora_shift = glue_add(-mora_width, cur.settings.moraadjustment)
        debugmessage('syllablespacing', 'mora adjustment: %fpt', cur.settings.moraadjustment[1]/2^16)
      end
    end
    debugmessage('syllablespacing', 'punctum mora shift: %fpt', mora_shift[1]/2^16)
    cur.mora_shift = mora_shift
  end
end

--- Find the left and right edges of an extra verse's text,
--- relative to its zero-width outer box: a centering kern followed by the
--- inner text hbox.
--- @param box node The outer hbox of the verse.
--- @return number The left edge, in sp.
--- @return number The right edge, in sp.
local function verse_edges(box)
  local left = 0
  for m in node.traverse(box.head) do
    if m.id == kern then
      left = left + m.kern
    elseif m.id == hlist then
      return left, left + m.width
    end
  end
  -- no inner hbox: zero width
  return left, left + 0
end

--- The horizontal gap between cur's and next's text at a given verse, which
--- both must have.  The boxes of verses 2+ are zero-width, so the position
--- of the text inside them (verse_edges) counts too.
--- @param cur table The current syllable.
--- @param verse number The verse.
--- @param next table The next syllable.
--- @return number The gap, in sp.
local function verse_gap(cur, verse, next)
  if verse == 1 then
    return node.dimensions(cur.text.next, cur.last.next) +
           node.dimensions(next.first, next.text)
  else
    local cur_box = cur.verses[verse].text
    local next_box = next.verses[verse].text
    local _, cur_right = verse_edges(cur_box)
    local next_left = verse_edges(next_box)
    return node.dimensions(cur_box.next, next_box) - cur_right + next_left
  end
end

--- Whether a syllable renders any text at a given verse. Measured on the
--- box itself rather than on raw_text, which only note syllables save
--- (a bar's own text counts too).
--- @param cur table A syllable.
--- @param verse number The verse.
--- @return boolean
local function verse_has_text(cur, verse)
  local content = verse_content_node(cur, verse)
  return content ~= nil and content.width ~= 0
end

--- The gap between cur's text at a given verse and the next text it must
--- stay clear of, or nil if there is none. Normally that is the adjacent
--- syllable's text. But if cur's word continues at this verse through note
--- syllables that are empty there (the connectors of a stacked word), their
--- boxes render nothing and can't mark a real boundary, so measure to the
--- text cur's word really runs into instead.  A stacked word (verse 2 or
--- below) also continues through bars that do not reach its verse.
--- @param cur table The current syllable.
--- @param verse number The verse.
--- @param next table The immediately following syllable.
--- @return number|nil The gap, in sp.
local function clearance_gap(cur, verse, next)
  local target = next
  local dash = verse_table(cur, verse).dash
  if cur.settings.showlyrics
      and (dash == dash_maybedash or dash == dash_hasdash) then
    local candidate = next
    while candidate ~= nil
        and (candidate.type == 'note'
             or (verse > 1 and verse_table(candidate, verse) == nil))
        and not verse_has_text(candidate, verse)
        and (verse_table(candidate, verse) or {}).dash ~= dash_endofword do
      candidate = syllables[candidate.next_sid]
    end
    if candidate ~= nil and verse_has_text(candidate, verse) then
      target = candidate
    end
  end
  if (verse_table(target, verse) or {}).text == nil then return nil end
  if target ~= next and verse == 1 then
    -- verse_gap's verse-1 formula only adds up for an adjacent pair
    return node.dimensions(cur.text.next, target.text)
  end
  return verse_gap(cur, verse, target)
end

-- NABC neumes sit in zero-width boxes (one per voice and syllable), so
-- they can extend past the edges of their syllable's notes. The
-- spacing functions below keep at least nabcintersyllablemingap
-- between the NABC neumes of consecutive syllables in the same voice
-- (issue #1715).
local nabc_voices = {'nabc', 'blnabc'}

--- Get the right edge of a syllable's NABC neumes, relative to the end of the syllable.
--- @param syl table The syllable.
--- @param voice string The NABC voice ('nabc' or 'blnabc').
--- @return int The right edge, in sp (usually negative).
local function get_nabc_end(syl, voice)
  local box = syl[voice]
  return node.dimensions(box.head) - node.dimensions(box.next, syl.last.next)
end

--- Get the left edge of a syllable's NABC neumes, relative to the beginning of the syllable.
--- @param syl table The syllable.
--- @param voice string The NABC voice ('nabc' or 'blnabc').
--- @return int The left edge, in sp.
local function get_nabc_begin(syl, voice)
  return node.dimensions(syl.first, syl[voice])
end

--- Compute how far the end of a bar syllable must be shifted so that the
--- NABC neumes of the syllables before and after it keep at least
--- nabcintersyllablemingap between them.
--- @param prev table The previous syllable.
--- @param cur table The bar syllable.
--- @param next table The next syllable.
--- @param prev_skip int Width of the previous syllable's syllablefinalskip to be treated as part of it, in sp.
--- @param cur_end int The end of the bar syllable, relative to its beginning, in sp.
--- @return int|nil The minimum shift of the end of the syllable, in sp, or nil if there is no constraint.
local function get_bar_nabc_end_shift(prev, cur, next, prev_skip, cur_end)
  if prev == nil or next == nil or cur.forced_line_break then return nil end
  local end_shift
  for _, voice in ipairs(nabc_voices) do
    -- Bar syllables normally carry no NABC of their own; if this one
    -- does, its neumes are not taken into account.
    if prev[voice] ~= nil and next[voice] ~= nil and cur[voice] == nil then
      local prev_nabc_end = get_nabc_end(prev, voice) + prev_skip
      local next_nabc_begin = cur_end + get_nabc_begin(next, voice)
      debugmessage('barspacing', 'previous %s end: %fpt', voice, prev_nabc_end/2^16)
      debugmessage('barspacing', 'next %s begin: %fpt', voice, next_nabc_begin/2^16)
      local shift = prev_nabc_end + cur.settings.nabcintersyllablemingap - next_nabc_begin
      end_shift = end_shift and math.max(end_shift, shift) or shift
    end
  end
  return end_shift
end

--- Determine the width of a \GreSyllable's syllable-final skip, which is
--- the last skip before the start of the next syllable.
--- @param cur table The current syllable.
--- @param next table The next syllable.
local function adjust_syllablefinalskip(cur, next)

  -- Several decisions depend on whether the next syllable starts with
  -- a bar or not.

  local next_is_bar = false

  if next ~= nil and next.type == 'bar' and not next.in_disc then
    -- In general, if next is a \GreBarSyllable, then it recomputes
    -- the space between cur and next, so cur doesn't need
    -- syllablefinalskip. This includes no-note syllables, but
    -- excludes clef changes (discretionaries), which are handled
    -- below.
    next_is_bar = true

  elseif next ~= nil then
    -- Otherwise, we check if next really starts with a bar (possibly
    -- preceded by a custos).
    
    -- If next is a clef change without a bar, it is a
    -- \GreBarSyllable, but we set next_is_bar to false, so there is
    -- still a syllablefinalskip in between. As far as the new bar
    -- spacing algorithm is concerned, this skip is part of both the
    -- text and notes of the current syllable (issue #1724).
    
    -- If next is a clef change with a bar, we set next_is_bar to
    -- true, even if a custos comes first (g+:c3).
    
    -- If next is a bar preceded by a custos (g+:), it is a
    -- \GreSyllable, but we set next_is_bar to true, which means there
    -- is no space in between (possibly a bug).
    
    local n = next.first_note_not_space
    -- Skip over non-notes and custoses
    while n ~= next.last_note.next and (not node_is_note(n) or has_attribute(n, note_type_attr, note_type_custos)) do
      n = n.next
    end
    if n ~= next.last_note.next and has_attribute(n, note_type_attr, note_type_bar) then
      next_is_bar = true
    end
  end
  debugmessage('syllablespacing', 'next_is_bar = %s', next_is_bar)
  
  local next_is_alteration = next ~= nil and next.alteration_shift ~= nil

  -- Just before the syllablefinalskip comes a penalty, which we adjust here.
  -- If the next syllable is a bar or clef change, don't allow a line break
  if next ~= nil and next.type == 'bar' then
    cur.penalty.penalty = tex.count['gre@space@count@nobreakpenalty']
  end

  -- In a few situations, we just zero out the syllablefinalskip and
  -- return. There is one more case below, after computing min_text_distance.
  if (next == nil or
      (next_is_bar and not cur.settings.newbarspacing and
       (cur.forced_line_break or next.text.width == 0)))
  then
    debugmessage('syllablespacing', '  syllable final skip = 0pt')
    node.setglue(cur.syllablefinalskip, 0, 0, 0)
    return
  end

  --- Compute minimum desired distances

  -- The minimum distance from text right edge to next text left edge.
  local min_text_distance
  if cur.end_of_word then
    if cur.settings.newbarspacing and next_is_bar then
      min_text_distance = dimen_to_glue(cur.settings.interwordspacetext_bars)
    else
      min_text_distance = cur.settings.interwordspacetext
    end
  else -- middle of word
    min_text_distance = dimen_to_glue(0)
  end
  cur.min_text_distance = min_text_distance -- needed by bar_syllable_spacing
  debugmessage('syllablespacing', '  min text distance = %s', glue_to_string(min_text_distance))
  
  -- One more case where there is no syllablefinalskip.
  -- The reason we do this here is that bar_syllable_spacing still needs cur.min_text_distance.
  if next_is_bar and cur.settings.newbarspacing then
    debugmessage('syllablespacing', '  syllable final skip = 0pt')
    node.setglue(cur.syllablefinalskip, 0, 0, 0)
    return
  end

  -- The minimum distance from notes right edge to next notes left edge.
  local min_notes_distance
  if not next_is_bar and not next_is_alteration then -- next note is ordinary
    if cur.end_of_word then
      min_notes_distance = cur.settings.interwordspacenotes
    else
      min_notes_distance = dimen_to_glue(cur.settings.intersyllablespacenotes)
    end
    if cur.mora_shift ~= nil then
      min_notes_distance = glue_add(min_notes_distance, cur.mora_shift)
    end

  elseif not next_is_alteration then -- next note is bar
    if cur.settings.newbarspacing then
      min_notes_distance = 0
    else
      min_notes_distance = cur.settings.notebarspace
    end
    
  else -- next note is alteration
    if cur.end_of_word then
      min_notes_distance = cur.settings.interwordspacenotes_alteration
    else
      min_notes_distance = dimen_to_glue(cur.settings.intersyllablespacenotes_alteration)
    end
  end

  debugmessage('syllablespacing', '  min notes distance = %s', glue_to_string(min_notes_distance))

  --- Compute how much to adjust the skip by.
  
  -- The distance from current text right edge to next text left edge,
  -- or nil if there is no text to keep clear of: then only the notes count.
  local text_distance = clearance_gap(cur, 1, next)
  local min_text_shift = nil
  if text_distance ~= nil then
    debugmessage('syllablespacing', '  text distance = %s', glue_to_string(text_distance))
    min_text_shift = glue_add(min_text_distance, -text_distance)
    debugmessage('syllablespacing', '  min text shift = %s', glue_to_string(min_text_shift))
  end

  -- The distance from current notes right edge to next notes left edge.
  local notes_distance = (
    node.dimensions(cur.last_note.next, cur.last.next) +
    node.dimensions(next.first, next.first_note)
  )
  debugmessage('syllablespacing', '  notes distance = %s', glue_to_string(notes_distance))
  
  local min_notes_shift = glue_add(min_notes_distance, -notes_distance)
  debugmessage('syllablespacing', '  min notes shift = %s', glue_to_string(min_notes_shift))

  local min_shift = min_notes_shift
  if min_text_shift ~= nil then
    min_shift = glue_max(min_text_shift, min_shift)
  end

  -- Each extra verse has its own word boundaries, so its own
  -- minimum distance (interwordspacetext where it ends a word) applies.
  if cur.verses ~= nil then
    for verse = 2, num_verses(cur) do
      local cl = cur.verses[verse]
      if cl ~= nil and cl.text ~= nil then
        local verse_distance = clearance_gap(cur, verse, next)
        if verse_distance ~= nil then
          debugmessage('syllablespacing', '  verse %d distance = %s', verse, glue_to_string(verse_distance))
          local min_verse_distance = (cl.dash == dash_endofword) and cur.settings.interwordspacetext or dimen_to_glue(0)
          min_shift = glue_max(min_shift, glue_add(min_verse_distance, -verse_distance))
        end
      end
    end
  end

  -- For each NABC voice present in both syllables, require at least
  -- nabcintersyllablemingap between the end of this syllable's neumes
  -- and the start of the next syllable's.
  for _, voice in ipairs(nabc_voices) do
    if cur[voice] ~= nil and next[voice] ~= nil then
      local nabc_distance = get_nabc_begin(next, voice) - get_nabc_end(cur, voice)
      debugmessage('syllablespacing', '  %s distance = %s', voice, glue_to_string(nabc_distance))
      local min_nabc_shift = glue_add(cur.settings.nabcintersyllablemingap, -nabc_distance)
      debugmessage('syllablespacing', '  min %s shift = %s', voice, glue_to_string(min_nabc_shift))
      min_shift = glue_max(min_shift, min_nabc_shift)
    end
  end

  local syllablefinalskip = {cur.syllablefinalskip.width, cur.syllablefinalskip.stretch, cur.syllablefinalskip.shrink}
  -- Satisfy the minimum spacing for notes, all verses and both NABC voices.
  syllablefinalskip = glue_add(syllablefinalskip, min_shift)
  -- If this syllable has a hyphen, add some additional stretch.
  -- Note: This happens even if there is no text (\gresetlyrics{invisible}).
  if cur.text and cur.dash == dash_hasdash then
    debugmessage('syllablespacing', '  adding stretch for hyphen: %s', glue_to_string(cur.settings.intersyllablespacestretchhyphen))
    syllablefinalskip = glue_add(syllablefinalskip, cur.settings.intersyllablespacestretchhyphen)
  end
  debugmessage('syllablespacing', '  syllable final skip = %s', glue_to_string(syllablefinalskip))
  node.setglue(cur.syllablefinalskip, table.unpack(syllablefinalskip))
end

--- Append material to the end of a syllable's raw_text.
--- @param cur table The current syllable.
--- @param head node The material to append.
local function add_to_raw_text(cur, head)
  -- Both cur.raw_text and head may be surrounded by markers (for
  -- point-and-click links). To allow ligaturing and kerning to
  -- occur, we need to discard head's markers and insert before
  -- cur.raw_text's closing marker.
  
  local last = cur.raw_text and node.tail(cur.raw_text)
  local tail = head and node.tail(head)
  if last ~= nil and last.id == whatsit then last = last.prev end
  if head ~= nil and head.id == whatsit then head = node.free(head) end
  if tail ~= nil and tail.id == whatsit then
    local del = tail
    tail = tail.prev
    node.free(del)
  end
  cur.raw_text = insert_list_after(cur.raw_text, last, head, tail)
end

--- Add a hyphen to the end of a syllable's text at a given verse.
--- Widening the first verse requires adjusting its alignment with the notes;
--- the extra verses sit in zero-width boxes, so only their text grows.
--- @param cur table The current syllable.
--- @param verse number The verse; defaults to 1.
local function add_hyphen(cur, verse)
  verse = verse or 1
  -- If the whole syllable has a style (\gre@fixedtextformat) then cur.font has this style too.
  local g = node.new(glyph)
  g.font = cur.font
  g.char = gregoriotex.hyphen

  -- Mark text as having a hyphen
  verse_store(cur, verse).dash = dash_hasdash

  if verse > 1 then
    local inner = verse_content_node(cur, verse)
    if inner == nil then
      node.free(g)
      return
    end
    -- Append a copy of the hyphen to the saved verse text (needed if the
    -- verse gets rewritten), and the hyphen itself to the verse's box.
    add_to_raw_text(verse_store(cur, verse), node.copy(g))
    if inner.head == nil then
      inner.head = g
    else
      node.insert_after(inner.head, node.tail(inner.head), g)
    end
    inner.head = shaping(inner.head)
    inner.width = node.rangedimensions(inner, inner.head)
    return
  end

  -- Append hyphen to saved syllable text (needed if the syllable gets rewritten).
  add_to_raw_text(cur, g)
  
  -- Replace actual syllable text
  local old_width = cur.text.width
  node.flush_list(cur.text.head)
  cur.text.head = shaping(node.copy_list(cur.raw_text))
  local new_width = node.rangedimensions(cur.text, cur.text.head)
  cur.text.width = new_width
  local width_change = new_width - old_width

  -- To keep the text and notes aligned, update the kern between text and notes.
  cur.text_notes_skip.kern = cur.text_notes_skip.kern - width_change

  cur.hyphen_width = width_change

  -- We also need to adjust the kern after the notes that moves
  -- to the right edge of the syllable. If this syllable ends up
  -- as the last of the line, \gre@calculateeolshift has already
  -- allocated space for the hyphen, and this adjustment is not
  -- necessary. So we want the adjustment to go after the
  -- endofsyllablepenalty, where it will disappear in case of a
  -- line break. But syllablefinalskip goes after the
  -- endofsyllablepenalty, so we can just let
  -- adjust_syllablefinalskip do all the work.

  -- Bug: if this syllable gets a hyphen and the next syllable is a
  -- bar, then the bar will have the wrong previousenddifference.
end

--- The distance between a syllable's text at a given verse and the
--- next text it runs into, to decide whether the verse needs a hyphen; nil
--- if there is no such text.
--- @param cur table The current syllable.
--- @param verse number The verse.
--- @param next table The next syllable.
--- @return number|nil The distance, in sp.
local function hyphen_distance(cur, verse, next)
  local text_distance = clearance_gap(cur, verse, next)
  if text_distance == nil then return nil end

  -- Replicate bug #1734: if next syllable is a bar, assume it has
  -- the bar and text centered, with no extra space.
  if (verse == 1 and next.type == 'bar' and cur.settings.newbarspacing) then
    local end_diff = node.dimensions(cur.text.next, cur.last_note.next)
    local next_notes_width = 0
    -- further bug: should the below ignore space around bar too?
    if next.first_note then
      next_notes_width = node.dimensions(next.first_note, next.last_note.next)
    end
    local next_begin_diff = (next_notes_width - next.text.width)/2
    text_distance = end_diff - next_begin_diff
  end
  return text_distance
end

--- Determine the width of a \GreSyllable's horizontal spacing.
local function note_syllable_spacing(cur, next)
  debugmessage('syllablespacing', 'after syllable %d', cur.sid)
    
  adjust_syllablefinalskip(cur, next)

  -- If lyrics are disabled, don't add a hyphen
  if not cur.settings.showlyrics then return end

  -- Since adding a hyphen makes cur wider, recompute syllablefinalskip
  local function readjust()
    if cur.syllablefinalskip and next ~= nil and next.type == 'note' then
      adjust_syllablefinalskip(cur, next)
    end
  end

  -- If hyphen was forced, add a hyphen, in every verse that has one.
  local forced_any = false
  for verse = 1, num_verses(cur) do
    local l = verse_table(cur, verse)
    if l ~= nil and l.text ~= nil and l.dash == dash_forced then
      debugmessage('syllablespacing', 'forced hyphen on verse %d', verse)
      add_hyphen(cur, verse)
      forced_any = true
    end
  end
  if forced_any then readjust() end

  if next == nil then return end

  -- If there is too much space between text, add a hyphen.  Each verse
  -- whose word continues is checked against the next text at the same
  -- verse.  A hyphen widens the text it is added to, which can change the
  -- spacing and so call for a hyphen on another verse: repeat until no
  -- hyphen is added.
  local added_this_round = true
  while added_this_round do
    added_this_round = false
    for verse = 1, num_verses(cur) do
      -- (an empty syllable in the middle of a word gets no hyphen)
      if (verse_table(cur, verse) or {}).dash == dash_maybedash
          and verse_has_text(cur, verse) then
        local text_distance = hyphen_distance(cur, verse, next)
        if text_distance ~= nil then
          debugmessage('syllablespacing', 'space between text nodes of verse %d: %.2fpt', verse, text_distance/2^16)
          local max_distance = cur.settings.maximumspacewithoutdash
          debugmessage('syllablespacing', 'maximum space without dash: %.2fpt', max_distance/2^16)
          if text_distance > max_distance then
            debugmessage('syllablespacing', 'verse %d needs hyphen', verse)
            add_hyphen(cur, verse)
            added_this_round = true
          end
        end
      end
    end
    if added_this_round then readjust() end
  end
end

--- Get the ends of the text and notes of the previous syllable, relative to the beginning of the current syllable.
--- @param prev node The previous syllable.
--- @param cur node The current syllable.
--- @return int The end of the text, in sp.
--- @return int The end of the notes, in sp.
--- @return int The end of the syllable, in sp (with punctum mora adjustment; used in old bar spacing only).
local function get_prev_ends(prev, cur)
  local prev_text_end, prev_notes_end
  local prev_end = 0
  if prev == nil then
    prev_text_end, prev_notes_end = 0, 0
  else
    prev_text_end = -node.dimensions(prev.text.next, prev.last.next)
    -- If previous text has a hyphen, ignore it.
    if prev.hyphen_width then
      prev_text_end = prev_text_end - prev.hyphen_width
    end
    prev_notes_end = -node.dimensions(prev.last_note.next, prev.last.next)
    -- Adjust if the previous note has a punctum mora.
    if prev.mora_shift ~= nil then
      local save = math.max(prev_text_end, prev_notes_end)
      prev_notes_end = prev_notes_end + prev.mora_shift[1]
      -- Recompute end of previous syllable as if the punctum mora were not there, but the syllablefinalskip (if any) is
      prev_end = math.max(prev_text_end, prev_notes_end) - save
      debugmessage('barspacing', 'punctum mora adjustment: %fpt', prev.mora_shift[1]/2^16)
    end
  end
  debugmessage('barspacing', 'previous text end: %fpt', prev_text_end/2^16)
  debugmessage('barspacing', 'previous notes end: %fpt', prev_notes_end/2^16)
  -- useful for comparison with previous version:
  debugmessage('barspacing', 'previous end difference: %fpt', (prev_notes_end-prev_text_end)/2^16)
  debugmessage('barspacing', 'previous syllable end: %fpt', prev_end/2^16)
  return prev_text_end, prev_notes_end, prev_end
end

--- Get the position of the penalty (that is, where a line break may occur).
--- @param cur node The current syllable.
local function get_penalty(cur)
  local penalty_pos
  if cur.penalty ~= nil then
    penalty_pos = node.dimensions(cur.first, cur.penalty.next)
  else
    -- Inside a discretionary or at the end of the score, there is no penalty.
    -- Set this to the right edge of the syllable.
    penalty_pos = node.dimensions(cur.first, cur.last.next)
  end
  debugmessage('barspacing', 'penalty position: %fpt', penalty_pos/2^16)
  return penalty_pos
end
  
--- Set the widths of all horizontal spaces in a \GreBarSyllable, using the new bar spacing algorithm.
--- @param prev node The previous syllable.
--- @param cur node The bar syllable.
--- @param next node The next syllable.
local function bar_syllable_spacing(prev, cur, next)
  debugmessage('barspacing', 'syllable %d', cur.sid)
  
  --[[ We want to satisfy the following constraints, from highest to lowest priority:
    (1) The offset between the current bar and text centers must not exceed a certain maximum.
    (2) The previous and next syllables must not overlap.
    (3) Minimize space between previous and next syllables.
    (4) Center the current bar between previous and next notes.
    (5) Center the current current text between previous and next text. ]]

  -- All positions are calculated relative to the beginning of the syllable.

  -- The end of the text and notes of the previous syllable.
  local prev_text_end, prev_notes_end = get_prev_ends(prev, cur)

  -- In most cases, the preceding syllable doesn't have
  -- syllablefinalskip. In the few exceptional cases, we treat the
  -- syllablefinalskip as if it were part of the previous text and
  -- notes.
  -- Also, if the preceding syllable is a bar syllable, ignore its syllablefinalskip.
  local prev_skip = 0
  if prev and prev.syllablefinalskip and prev.type == 'note' then
    prev_skip = prev.syllablefinalskip.width or prev.syllablefinalskip.kern
    prev_text_end = prev_text_end + prev_skip
    prev_notes_end = prev_notes_end + prev_skip
  end

  -- The current syllable.
  
  -- The space available to the text and notes depends on the next
  -- syllable's begin difference even if the next syllable is on the
  -- next line (bug #959).

  -- It is possible to have glue here: (1) if this is a clef change,
  -- the space before can be \gre@space@skip@interwordspacetext
  -- (possibly a bug); (2) if there are no notes, the space after can
  -- be \gre@space@skipinterwordspacenotes. We discard the stretch/shrink.

  local space_before_text = 0
  local space_after_text = 0
  if cur.text.width > 0 then
    space_before_text = prev and prev.min_text_distance and prev.min_text_distance[1] or 0
    if cur.end_of_word then
      space_after_text = cur.settings.interwordspacetext_bars
    end
  else
    -- If there is no text, ignore prev.min_text_distance and split
    -- current min_text_distance evenly before and after.
    local space_for_text
    if cur.end_of_word then
      space_for_text = cur.settings.interwordspacetext_bars_notext
    end
    space_before_text = tex.round(space_for_text/2)
    space_after_text = tex.round(space_for_text/2)
  end
  cur.min_text_distance = dimen_to_glue(space_after_text)
  debugmessage('barspacing', 'space before text: %fpt', space_before_text/2^16)
  debugmessage('barspacing', 'space after text: %fpt', space_after_text/2^16)
  -- text_req includes space before and after
  local text_req = space_before_text + cur.text.width + space_after_text
  debugmessage('barspacing', 'space required for text: %fpt', text_req/2^16)
  local text_center = node.dimensions(cur.first, cur.text) + tex.round(cur.text.width/2)
  debugmessage('barspacing', 'text center: %fpt', text_center/2^16)

  -- If there are notes, then notes_width does include the space
  -- before and after, and we don't add extra space. But if there are
  -- no notes, then notes_width is 0, and we add some extra space.
  local notes_width = node.dimensions(cur.first_note, cur.last_note.next)
  debugmessage('barspacing', 'width of notes: %fpt', notes_width/2^16)
  -- notes_req always includes the space before and after.
  local notes_req = notes_width
  if notes_width == 0 then
    notes_req = notes_req + cur.settings.interwordspacenotes[1]
  end
  debugmessage('barspacing', 'space required for notes: %fpt', notes_req/2^16)
  local space_after_notes = node.dimensions(cur.last_note_not_space.next, cur.last_note.next)
  debugmessage('barspacing', 'space after notes: %fpt', space_after_notes/2^16)
  local notes_center = node.dimensions(cur.first, cur.first_note) + tex.round(notes_width/2)
  debugmessage('barspacing', 'notes center: %fpt', notes_center/2^16)

  -- The end of the syllable, which is also the beginning of the next syllable.
  local cur_end = node.dimensions(cur.first, cur.last.next)
  debugmessage('barspacing', 'syllable width: %fpt', cur_end/2^16)

  local penalty_pos = get_penalty(cur)

  -- The beginning of the text and notes of the next syllable.
  local next_text_begin, next_notes_begin
  if next == nil or cur.forced_line_break then
    next_text_begin, next_notes_begin = cur_end, cur_end
  else
    next_text_begin = cur_end + node.dimensions(next.first, next.text) 
    next_notes_begin = cur_end + node.dimensions(next.first, next.first_note)
    -- Replicate bug #1734: if next syllable is a bar, then ignore space before it
    if next.type == 'bar' then
      next_notes_begin = next_notes_begin + node.dimensions(next.first_note, next.first_note_not_space)
    end
    -- Adjust if the next note has an alteration.
    if cur.type == 'bar' and next.alteration_shift ~= nil and not cur.in_disc then
      debugmessage('barspacing', 'alteration shift: %fpt', next.alteration_shift/2^16)
      next_notes_begin = next_notes_begin + next.alteration_shift
    end
  end
  debugmessage('barspacing', 'next text begin: %fpt', next_text_begin/2^16)
  debugmessage('barspacing', 'next notes begin: %fpt', next_notes_begin/2^16)
  -- useful for comparison with previous version:
  debugmessage('barspacing', 'next begin difference: %fpt', (next_text_begin-next_notes_begin)/2^16)
  
  -- Calculate space needed, assuming no offset limits.
  local end_shift = math.max(
    prev_notes_end + notes_req - next_notes_begin, -- notes touch prev and next notes
    prev_text_end + text_req - next_text_begin, -- text touches prev and next text
    prev_notes_end - next_text_begin, -- prev notes touch next text
    prev_text_end - next_notes_begin -- prev text touches next notes
  )

  -- Each extra verse of the previous syllable must stay clear of
  -- the same verse of the next syllable, as the main verse does (the verses
  -- of the bar syllable itself are not taken into account).
  if (prev ~= nil and next ~= nil and not cur.forced_line_break
      and prev.verses ~= nil and next.verses ~= nil) then
    for verse = 2, math.min(num_verses(prev), num_verses(next)) do
      if verse_has_text(prev, verse) and verse_has_text(next, verse) then
        local prev_box = prev.verses[verse].text
        local next_box = next.verses[verse].text
        local _, prev_right = verse_edges(prev_box)
        local next_left = verse_edges(next_box)
        local prev_verse_end = -node.dimensions(prev_box.next, prev.last.next) + prev_right + prev_skip
        local next_verse_begin = cur_end + node.dimensions(next.first, next_box) + next_left
        local space = 0
        if prev.verses[verse].dash == dash_endofword then
          space = cur.settings.interwordspacetext_bars_notext
        end
        debugmessage('barspacing', 'verse %d: previous end %fpt, next begin %fpt', verse, prev_verse_end/2^16, next_verse_begin/2^16)
        end_shift = math.max(end_shift, prev_verse_end + space - next_verse_begin)
      end
    end
  end
  -- prev NABC neumes keep the minimum gap from next NABC neumes
  local nabc_end_shift = get_bar_nabc_end_shift(prev, cur, next, prev_skip, cur_end)
  if nabc_end_shift ~= nil then
    end_shift = math.max(end_shift, nabc_end_shift)
  end
  debugmessage('barspacing', 'new syllable width: %fpt', (cur_end+end_shift)/2^16)
  
  -- Center notes in its available space.
  local new_notes_center = tex.round((prev_notes_end + next_notes_begin + end_shift)/2)
  debugmessage('barspacing', 'new notes center: %fpt', new_notes_center/2^16)
  local new_text_center
  if cur.text.width == 0 then
    -- If there is no text, just center it directly under the bar.
    new_text_center = new_notes_center
    debugmessage('barspacing', 'new text center: %fpt', new_text_center/2^16)
  else
    -- Don't let text offset exceed offset limits.
    -- Center text in its available space.
    new_text_center = tex.round((prev_text_end + next_text_begin + end_shift)/2)
    debugmessage('barspacing', 'new text center: %fpt', new_text_center/2^16)
    
    local new_text_offset = new_text_center - new_notes_center
    debugmessage('barspacing', 'new text offset: %fpt', new_text_offset/2^16)
    
    local max_offset_left, max_offset_right
    if cur.clearsyllable ~= nil then
      -- Cleared syllable
      max_offset_left = 0
      max_offset_right = 0
    elseif cur.forced_line_break then
      -- Last syllable before forced break
      max_offset_left = cur.settings.maxbaroffsettextleft_eol
      max_offset_right = cur.settings.maxbaroffsettextright_eol
    elseif notes_width > 0 then
      -- The most common case
      max_offset_left = cur.settings.maxbaroffsettextleft
      max_offset_right = cur.settings.maxbaroffsettextright
    else
      -- A no-note syllable
      max_offset_left = cur.settings.maxbaroffsettextleft_nobar
      max_offset_right = cur.settings.maxbaroffsettextright_nobar
    end
    debugmessage('barspacing', 'maximum offset to left: %fpt', max_offset_left/2^16)
    debugmessage('barspacing', 'maximum offset to right: %fpt', max_offset_right/2^16)
    
    if new_text_offset > max_offset_right then
      -- Move text to the left
      new_text_center = new_notes_center + max_offset_right
      -- If text collides, move both text and notes to the right
      local overlap = prev_text_end - (new_text_center - tex.round(text_req/2))
      if overlap > 0 then
        new_text_center = new_text_center + overlap
        new_notes_center = new_notes_center + overlap
        -- If notes collide, increase space
        overlap = (new_notes_center + tex.round(notes_req/2)) - (next_notes_begin + end_shift)
        if overlap > 0 then
          end_shift = end_shift + overlap
        end
      end
    elseif new_text_offset < -max_offset_left then
      -- Move text to the right
      new_text_center = new_notes_center - max_offset_left
      -- If text collides, move both text and notes to the left
      local overlap = (new_text_center + tex.round(text_req/2)) - (next_text_begin + end_shift)
      if overlap > 0 then
        new_text_center = new_text_center - overlap
        new_notes_center = new_notes_center - overlap
        -- If notes collide, increase space
        overlap = prev_notes_end - (new_notes_center - tex.round(notes_req/2))
        if overlap > 0 then
          new_text_center = new_text_center + overlap
          new_notes_center = new_notes_center + overlap
          end_shift = end_shift + overlap
        end
      end
    end
    debugmessage('barspacing', 'new text center: %fpt', new_text_center/2^16)
    debugmessage('barspacing', 'new notes center: %fpt', new_notes_center/2^16)
    debugmessage('barspacing', 'new syllable width: %fpt', (cur_end + end_shift)/2^16)
  end

  -- Position of syllable-final penalty
  local new_penalty_pos
  if cur.settings.eolshiftsenabled then
    debugmessage('barspacing', 'custos width: %fpt', cur.custos_width/2^16)
    new_penalty_pos = math.max(
      new_text_center + tex.round(text_req/2) - space_after_text - cur.custos_width,
      new_notes_center + tex.round(notes_req/2) - space_after_notes
    )
  else
    -- When eolshifts are disabled, the bar retains the space
    -- afterwards (possibly a bug).
    new_penalty_pos = math.max(
      new_text_center + tex.round(text_req/2) - space_after_text,
      new_notes_center + tex.round(notes_req/2)
    )
  end
  debugmessage('barspacing', 'new penalty position: %fpt', new_penalty_pos/2^16)
  
  -- Compute how much everything should shift by.
  local text_shift = new_text_center - text_center
  debugmessage('barspacing', 'shift text by: %fpt', text_shift/2^16)
  local notes_shift = new_notes_center - notes_center
  debugmessage('barspacing', 'shift notes by: %fpt', notes_shift/2^16)
  local penalty_shift = new_penalty_pos - penalty_pos
  debugmessage('barspacing', 'shift penalty by: %fpt', penalty_shift/2^16)
  debugmessage('barspacing', 'shift end by: %fpt', end_shift/2^16)

  -- Apply the shifts.
  cur.before_text_skip.kern = cur.before_text_skip.kern + text_shift
  cur.text_notes_skip.kern = cur.text_notes_skip.kern - text_shift + notes_shift
  cur.after_notes_skip.kern = cur.after_notes_skip.kern - notes_shift + penalty_shift
  if cur.syllablefinalskip ~= nil and not (next == nil or cur.forced_line_break) then
    if cur.syllablefinalskip.id == kern then -- possible inside discretionary
      cur.syllablefinalskip.kern = cur.syllablefinalskip.kern - penalty_shift + end_shift
    elseif cur.syllablefinalskip.id == glue then
      local skip = table.pack(node.getglue(cur.syllablefinalskip))
      skip = glue_add(skip, - penalty_shift + end_shift)
      skip = glue_add(skip, cur.settings.bar_rubber)
      node.setglue(cur.syllablefinalskip, table.unpack(skip))
    end
  end
end

--- Set the widths of all horizontal spaces in a \GreBarSyllable, using the old bar spacing algorithm.
--- @param prev node The previous syllable.
--- @param cur node The bar syllable.
--- @param next node The next syllable.
local function old_bar_syllable_spacing(prev, cur, next)
  debugmessage('barspacing', 'syllable %d', cur.sid)
  
  -- The end of the text and notes of the previous syllable.
  local prev_text_end, prev_notes_end, prev_end = get_prev_ends(prev, cur)

  local text_begin = node.dimensions(cur.first, cur.text)
  local text_end = text_begin + cur.text.width
  
  -- Width of notes including built-in space
  local notes_begin = node.dimensions(cur.first, cur.first_note)
  local notes_width = node.dimensions(cur.first_note, cur.last_note.next)
  local notes_end = notes_begin + notes_width
  debugmessage('barspacing', 'notes begin: %fpt', notes_begin/2^16)
  debugmessage('barspacing', 'notes width: %fpt', notes_width/2^16)

  local penalty_pos = get_penalty(cur)

  -- The end of the syllable, which is also the beginning of the next syllable.
  local cur_end = node.dimensions(cur.first, cur.last.next)
  debugmessage('barspacing', 'syllable width: %fpt', cur_end/2^16)
  
  -- The beginning of the text and notes of the next syllable.
  local next_text_begin, next_notes_begin
  if next == nil or cur.forced_line_break then
    next_text_begin, next_notes_begin = cur_end, cur_end
  else
    next_text_begin = cur_end + node.dimensions(next.first, next.text) 
    next_notes_begin = cur_end + node.dimensions(next.first, next.first_note)
  end  
  debugmessage('barspacing', 'next text begin: %fpt', next_text_begin/2^16)
  debugmessage('barspacing', 'next notes begin: %fpt', next_notes_begin/2^16)
  -- useful for comparison with previous version:
  debugmessage('barspacing', 'next begin difference: %fpt', (next_text_begin-next_notes_begin)/2^16)
  
  -- Minimum shift so that prev NABC neumes keep the minimum gap from next NABC neumes
  local nabc_end_shift = get_bar_nabc_end_shift(prev, cur, next, 0, cur_end)

  local new_text_begin, new_notes_begin, end_shift
  local end_glue = dimen_to_glue(0)
  if cur.text.width == 0 then
    debugmessage('barspacing', 'bar has no text')
    -- The notes should have at least notebarspace around the notes on either side
    local notes_req = notes_width + 2*cur.settings.notebarspace[1]
    debugmessage('barspacing', 'minimum space for notes: %fpt', notes_req/2^16)
    -- Minimum distance between the previous and next syllable
    local syllable_req
    if prev_notes_end < prev_text_end then
      syllable_req = cur.settings.interwordspacetext[1]
    else
      syllable_req = cur.settings.interwordspacenotes[1]
    end
    debugmessage('barspacing', 'minimum space for syllable: %fpt', syllable_req/2^16)
    end_shift = math.max(prev_notes_end + notes_req - next_notes_begin, prev_end + syllable_req - cur_end)
    if nabc_end_shift ~= nil then
      end_shift = math.max(end_shift, nabc_end_shift)
    end
    debugmessage('barspacing', 'shift end by: %fpt', end_shift/2^16)
    -- Move the (empty) text as far right as possible so as not to interfere with hyphenation
    new_text_begin = next_text_begin
    -- Center notes between previous and next notes
    new_notes_begin = tex.round((prev_notes_end + next_notes_begin + end_shift - notes_width)/2)
    debugmessage('barspacing', 'new notes begin: %fpt', new_notes_begin/2^16)
    -- If notes end earlier than previous text, move notes right (but don't move end of syllable)
    new_notes_begin = math.max(new_notes_begin, prev_text_end - notes_width)
    debugmessage('barspacing', 'new notes begin: %fpt', new_notes_begin/2^16)
    -- If notes begin later than next text, move end of syllable right (rather than move notes left)
    end_shift = math.max(end_shift, new_notes_begin - next_text_begin)
    -- The penalty is at the end of the notes (even if the text is longer, probably a bug)
    new_penalty_pos = new_notes_begin + notes_width
  else
    debugmessage('barspacing', 'bar has text')
    -- The text begins at the beginning of the syllable.
    -- Bug: If the bar is wider than the notes, it could overlap the preceding notes.
    new_text_begin = prev_end
    new_notes_begin = prev_end - text_begin + notes_begin
    new_penalty_pos = math.max(new_notes_begin + notes_width, prev_end + cur.text.width)
    local final_skip
    if text_end < notes_end then
      if next_notes_begin < next_text_begin then
        final_skip = cur.settings.notebarspace
      else
        final_skip = cur.settings.textbartextspace
      end
    else
      if next_text_begin < next_notes_begin then
        final_skip = cur.settings.textbartextspace
      else
        final_skip = cur.settings.interwordspacetext
      end
    end
    end_shift = glue_add(new_penalty_pos, final_skip)[1] - cur_end
    if nabc_end_shift ~= nil then
      end_shift = math.max(end_shift, nabc_end_shift)
    end
    end_glue[2], end_glue[3] = final_skip[2], final_skip[3]
  end
  
  -- Compute how much everything should shift by.
  local text_shift = new_text_begin - text_begin
  debugmessage('barspacing', 'shift text by: %fpt', text_shift/2^16)
  local notes_shift = new_notes_begin - notes_begin
  debugmessage('barspacing', 'shift notes by: %fpt', notes_shift/2^16)
  local penalty_shift = new_penalty_pos - penalty_pos
  debugmessage('barspacing', 'shift penalty by: %fpt', penalty_shift/2^16)
  debugmessage('barspacing', 'shift end by: %fpt', end_shift/2^16)

  -- Apply the shifts.
  cur.before_text_skip.kern = cur.before_text_skip.kern + text_shift
  cur.text_notes_skip.kern = cur.text_notes_skip.kern - text_shift + notes_shift
  cur.after_notes_skip.kern = cur.after_notes_skip.kern - notes_shift + penalty_shift
  if cur.syllablefinalskip ~= nil and not (next == nil or cur.forced_line_break) then
    if cur.syllablefinalskip.id == kern then -- possible inside discretionary
      cur.syllablefinalskip.kern = cur.syllablefinalskip.kern - penalty_shift + end_shift
    elseif cur.syllablefinalskip.id == glue then
      cur.syllablefinalskip.width = cur.syllablefinalskip.width - penalty_shift + end_shift
      cur.syllablefinalskip.stretch, cur.syllablefinalskip.shrink = end_glue[2], end_glue[3]
    end
  end
end

local function syllable_spacing()
  for sid, cur in pairs(syllables) do
    local prev = syllables[cur.prev_sid]
    local next = syllables[cur.next_sid]
    if next ~= nil then calculate_alteration_shift(next) end
    calculate_punctum_mora_shift(cur, next)
    if cur.type == 'note' then
      note_syllable_spacing(cur, next)
    elseif cur.type == 'bar' then
      if cur.settings.newbarspacing then
        bar_syllable_spacing(prev, cur, next)
      else
        old_bar_syllable_spacing(prev, cur, next)
      end
    end
  end
end
  
--- Clear all syllables that are marked for clearing.
local function syllable_clearing()
  for sid, cur in pairs(syllables) do
    local prev = syllables[cur.prev_sid]
    if cur.clearsyllable and prev then
      debugmessage('clear', 'syllable %d', sid)

      local kern = 0
      -- current text must begin at or after prev notes' end
      if prev.last_note and cur.text then
        local overlap = -(node.dimensions(prev.last_note.next, prev.last.next) +
                          node.dimensions(cur.first, cur.text))
        if cur.type == 'bar' and prev.mora_shift then
          overlap = overlap + prev.mora_shift[1]
        end
        debugmessage('clear', ' text-note overlap %fpt', overlap/2^16)
        kern = math.max(kern, overlap)
      end
      -- current notes must begin at or after prev text's end
      if prev.text and cur.first_note then
        local overlap = -(node.dimensions(prev.text.next, prev.last.next) +
                          node.dimensions(cur.first, cur.first_note))
        debugmessage('clear', ' note-text overlap %fpt', overlap/2^16)
        kern = math.max(kern, overlap)
      end
      debugmessage('clear', ' kern %fpt', kern/2^16)
      cur.clearsyllable.kern = kern
    end
  end
end

--- Rewrite all syllable texts at a given verse that have no space in
--- between them, so that ligaturing and kerning can take place.  Each verse
--- has its own word boundaries, so each is rewritten independently.
--- @param verse number The verse to rewrite.
local function rewrite_verse(verse)
  local start = 1
  local num_syllables = #syllables
  while start <= num_syllables do
    -- Find longest run of syllables, starting from start, that have
    -- zero distance between their text boxes at this verse.
    -- Note: It's safe to assume that consecutive syllables are numbered consecutively,
    -- because we don't rewrite into or out of discretionaries. If this changes, then
    -- the code below must be updated accordingly.
    if not syllables[start].settings['syllablerewriting']
        or (verse_table(syllables[start], verse) or {}).text == nil then
      start = start + 1
    else
      local stop = start
      while stop+1 <= num_syllables do
        local nxt = syllables[stop+1]
        -- There are several conditions that prevent syllable rewriting:
        -- if syllablerewriting is disabled
        if not nxt.settings.syllablerewriting then break end
        -- if either text node is missing (at this verse)
        if (verse_table(nxt, verse) or {}).text == nil then break end
        -- don't rewrite across a line break
        if gregoriotex.is_last_syllable_id_on_line(stop) then break end
        -- don't rewrite across a hyphen (at this verse)
        if verse_table(syllables[stop], verse).dash == dash_hasdash then break end
        -- if either syllable is a \GreBarSyllable
        if not (syllables[stop].type == 'note' and nxt.type == 'note') then break end
        -- don't rewrite across a nonzero space (at this verse)
        if (verse == 1
              and node.dimensions(syllables[stop].text.next, nxt.text)
              or verse_gap(syllables[stop], verse, nxt)) ~= 0 then
          break
        end
        stop = stop + 1
      end
      -- Concatenate this verse's text boxes into one box.
      if start < stop then
        debugmessage('syllablerewriting', 'merge verse %d syllables %d-%d', verse, start, stop)
        for sid = start+1, stop do
          -- Extend new text
          local store = verse_store(syllables[sid], verse)
          local n = store.raw_text
          store.raw_text = nil
          add_to_raw_text(verse_store(syllables[start], verse), n)
        end
        local head = shaping(node.copy_list(verse_store(syllables[start], verse).raw_text))
        for sid = start, stop do
          -- Rewrite text, inserting kerns to preserve widths
          local content = verse_content_node(syllables[sid], verse)
          local del = content.head
          content.head = nil
          node.flush_list(del)
          local kern = node.new(kern, 'userkern')
          kern.kern = content.width
          if sid == start then
            content.head = head
            kern.kern = kern.kern - node.dimensions(head)
            content.head = node.insert_after(head, tail, kern)
          else
            content.head = kern
            verse_store(syllables[sid], verse).is_merged = true
          end
        end
      end
      start = stop + 1
    end
  end
end

--- Rewrite all syllable texts that have no space in between them, so that
--- ligaturing and kerning can take place.
local function syllable_rewriting()
  for verse = 1, max_verse() do
    rewrite_verse(verse)
  end
end

gregoriotex.save_syllable_info = save_syllable_info
gregoriotex.save_post_syllable = save_post_syllable
gregoriotex.set_lyric_verse_dash = set_lyric_verse_dash
gregoriotex.save_syllable_texts = save_syllable_texts
gregoriotex.current_syllable = current_syllable
gregoriotex.free_syllables = free_syllables
gregoriotex.scan_syllables = scan_syllables
gregoriotex.syllable_spacing = syllable_spacing
gregoriotex.syllable_clearing = syllable_clearing
gregoriotex.syllable_rewriting = syllable_rewriting
gregoriotex.add_hyphen = add_hyphen
gregoriotex.lyric_verse = verse_table
gregoriotex.num_verses = num_verses
