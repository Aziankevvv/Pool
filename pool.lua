-- Touch Pool for ComputerCraft / CC:Tweaked
-- Save as pool.lua and run: pool

local monitor, soundSpeaker, speakerName
for _, name in ipairs(peripheral.getNames()) do
  local kind = peripheral.getType(name)
  if kind == "monitor" and not monitor then
    monitor = peripheral.wrap(name)
  end
end
if not monitor then
  print("Connect a monitor directly to the computer and run pool again.")
  return
end

monitor.setTextScale(0.5)
local W, H = monitor.getSize()
local menuFrame = 0
local menuButtonW = math.max(1, math.min(28, W - 4))
local menuButtonX = math.max(1, math.floor((W - menuButtonW) / 2) + 1)
local menuButton1Y = math.max(6, math.floor(H / 2) - 5)
local menuButton2Y = menuButton1Y + 4
local menuButton3Y = menuButton2Y + 4
-- Render each frame off-screen, then reveal it once it is complete.
local displayBuffer = window.create(monitor, 1, 1, W, H, false)
local oldTerm = term.redirect(displayBuffer)
local C = colors

local function findSpeaker()
  if peripheral.getType("left") == "speaker" then return peripheral.wrap("left"), "left" end
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.getType(name) == "speaker" then return peripheral.wrap(name), name end
  end
end

soundSpeaker, speakerName = findSpeaker()
local soundMessage
local soundButtonLabel = "TEST SOUND"
local soundButtonX = math.max(1, math.floor((W - #soundButtonLabel - 2) / 2) + 1)

local minecraftMinor = tonumber(tostring(_HOST or ""):match("Minecraft%s+1%.(%d+)"))

local function playGameSound(name, volume, pitch, instrument, notePitch)
  if not soundSpeaker then return false end
  -- Older Minecraft versions use different note-block names and have no amethyst.
  if minecraftMinor and minecraftMinor < 13 and name == "minecraft:block.note_block.basedrum" then
    name = "minecraft:block.note.basedrum"
  end
  if minecraftMinor and minecraftMinor < 17 and name == "minecraft:block.amethyst_block.hit" then
    local ok, played = pcall(function() return soundSpeaker.playNote(instrument, volume, notePitch) end)
    return ok and played == true
  end
  local ok, played = pcall(function()
    return soundSpeaker.playSound(name, volume, pitch)
  end)
  if ok and played then return true end
  local noteOk, notePlayed = pcall(function()
    return soundSpeaker.playNote(instrument, volume, notePitch)
  end)
  return noteOk and notePlayed == true
end

local bg = C.green
local tableTop, tableBottom = 3, H - 1
local tableSpan = tableBottom - tableTop
local tableWidth = math.min(W - 6, math.max(24, math.floor(tableSpan * 1.6)))
local tableLeft = math.floor((W - tableWidth) / 2)
local tableRight = tableLeft + tableWidth
-- Ball sprites occupy a 5x3 terminal-cell footprint with 2x3 pixels per cell.
local BALL_R = 1
local BALL_HALF_W, BALL_HALF_H = 2 * BALL_R, BALL_R
-- Include half a terminal cell beyond the outermost painted cell centers.
local BALL_HIT_X, BALL_HIT_Y = BALL_HALF_W + 0.5, BALL_HALF_H + 0.5
local ballSprite = {}
do
  -- Center the circle on a pixel so the sprite has the same width and height.
  local radius = 4.2 * BALL_R
  for row = -BALL_HALF_H, BALL_HALF_H do
    ballSprite[row] = {}
    for col = -BALL_HALF_W, BALL_HALF_W do
      local mask = 0
      for pixelY = 0, 2 do
        for pixelX = 0, 1 do
          local x, y = 2 * col + pixelX, 3 * row + pixelY - 1
          if x*x + y*y <= radius*radius then mask = mask + 2^(2 * pixelY + pixelX) end
        end
      end
      ballSprite[row][col] = mask
    end
  end
end
local POCKET_DRAW_RADIUS = 3
local POCKET_CAPTURE_RADIUS = math.sqrt(BALL_HIT_X^2 + BALL_HIT_Y^2) + 1.5
local pocketSprite = {}
do
  for row = -POCKET_DRAW_RADIUS, POCKET_DRAW_RADIUS do
    pocketSprite[row] = {}
    for col = -POCKET_DRAW_RADIUS, POCKET_DRAW_RADIUS do
      local outerMask, innerMask = 0, 0
      for pixelY = 0, 2 do
        for pixelX = 0, 1 do
          local x, y = 2 * col + pixelX - 0.5, 3 * row + pixelY - 1
          local distance = x*x + y*y
          local bit = 2^(2 * pixelY + pixelX)
          if distance <= 6.3^2 then outerMask = outerMask + bit end
          if distance <= 4.8^2 then innerMask = innerMask + bit end
        end
      end
      pocketSprite[row][col] = {outerMask, innerMask}
    end
  end
end
local cueSpotY = tableTop + BALL_HIT_Y + 1
local balls, mode, turn, aim, power, state, message
local solidsLeft, stripesLeft, group, winner
local cpuDryShots = 0
local shotPotted, shotScratch, shotPlayer = {}, false, 1
local shotFirstHit, breakOpen, shotIsBreak, shotOwnRemainingAtStart = nil, true, false, nil
local shotRailAfterHit, shotRailHits = false, {}
local eightSpotX, eightSpotY
local cx, cy = math.floor((tableLeft + tableRight) / 2), math.floor((tableTop + tableBottom) / 2)

local function writeAt(x, y, s, fg, back)
  if y < 1 or y > H then return end
  term.setCursorPos(math.max(1, x), y)
  if fg then term.setTextColor(fg) end
  if back then term.setBackgroundColor(back) end
  term.write(s)
end

local function writePixels(x, y, mask, color, background)
  if mask == 63 then
    writeAt(x, y, " ", C.black, color)
  elseif mask >= 32 then
    writeAt(x, y, string.char(191 - mask), background, color)
  elseif mask > 0 then
    writeAt(x, y, string.char(128 + mask), color, background)
  end
end

local function button(x, y, label, active)
  local s = "[" .. label .. "]"
  writeAt(x, y, s, active and C.black or C.white, active and C.yellow or C.gray)
end

local function drawMenuButton(y, label, fillColor)
  local edge = menuFrame % 2 == 0 and "=" or "-"
  local text = "  " .. label .. "  "
  if #text > menuButtonW then text = string.sub(text, 1, menuButtonW) end
  local padding = menuButtonW - #text
  local leftPadding = math.floor(padding / 2)
  local center = string.rep(" ", leftPadding) .. text .. string.rep(" ", padding - leftPadding)
  writeAt(menuButtonX, y, string.rep(edge, menuButtonW), C.cyan, C.black)
  writeAt(menuButtonX, y + 1, center, C.black, fillColor)
  writeAt(menuButtonX, y + 2, string.rep(edge, menuButtonW), C.cyan, C.black)
end

local function drawMenu()
  local starColors = {C.blue, C.cyan, C.purple, C.lightBlue}
  local starCount = math.max(12, math.floor(W * H / 35))
  for i = 1, starCount do
    local speed = i % 3 + 1
    local x = 2 + ((i * 11 + menuFrame * speed) % math.max(W - 2, 1))
    local y = 2 + ((i * 7 + math.floor(menuFrame * (i % 2 + 1) / 2)) % math.max(H - 3, 1))
    local glyph = (i + menuFrame) % 9 == 0 and "*" or "."
    writeAt(x, y, glyph, starColors[(i + menuFrame) % #starColors + 1], C.black)
  end

  local title = "TOUCH POOL"
  writeAt(math.max(1, math.floor((W - #title) / 2) + 1), 2, title,
    menuFrame % 2 == 0 and C.cyan or C.lightBlue, C.black)
  button(soundButtonX, 4, soundButtonLabel, soundSpeaker ~= nil)
  local soundText = soundMessage or (speakerName and ("Speaker: " .. speakerName) or "No speaker connected")
  soundText = string.sub(soundText, 1, W)
  writeAt(math.max(1, math.floor((W - #soundText) / 2) + 1), 5, soundText, C.lightGray, C.black)
  drawMenuButton(menuButton1Y, "VS COMPUTER", C.cyan)
  drawMenuButton(menuButton2Y, "2 PLAYERS", C.lime)
  drawMenuButton(menuButton3Y, "COMPUTER VS COMPUTER", C.orange)
  if H > menuButton3Y + 3 then
    local footer = "TOUCH A MODE TO PLAY"
    writeAt(math.max(1, math.floor((W - #footer) / 2) + 1), H - 1, footer, C.lightGray, C.black)
  end
end

local function ballCount(kind)
  local n = 0
  for _, b in ipairs(balls) do if b.kind == kind and b.live then n = n + 1 end end
  return n
end

local function setup()
  balls = {}
  cx, cy = math.floor((tableLeft + tableRight) / 2), math.floor((tableTop + tableBottom) / 2)
  -- The cue ball is alone at the head spot; the triangle sits at the foot end.
  balls[#balls + 1] = {x = cx, y = cueSpotY, vx = 0, vy = 0, kind = "cue", glyph = "0", color = C.white, live = true}
  local rowGap = 2.0 * BALL_R
  -- Keep the outer rack balls out of the larger pockets on narrow tables.
  local rackHalfWidth = math.min(cx - tableLeft, tableRight - cx) - POCKET_CAPTURE_RADIUS
  local colGap = math.min(4.6 * BALL_R, rackHalfWidth / 2)
  local sx = cx
  local sy = tableBottom - BALL_HIT_Y - 4 * rowGap
  eightSpotX, eightSpotY = sx, sy + 2 * rowGap
  local palette = {C.yellow,C.red,C.orange,C.blue,C.magenta,C.cyan,C.lime,C.black,C.purple,C.pink,C.lightBlue,C.brown,C.orange,C.gray,C.lightGray}
  local rackNumbers = {1, 9, 2, 3, 8, 10, 11, 4, 12, 5, 6, 13, 7, 14, 15}
  for row = 1, 5 do
    for col = 1, row do
      local number = rackNumbers[#balls]
      local kind = number == 8 and "eight" or (number < 8 and "solid" or "stripe")
      local ballColor = number == 13 and C.orange or palette[number]
      balls[#balls + 1] = {x = sx + (col - (row + 1) / 2) * colGap, y = sy + (row - 1) * rowGap,
        vx = 0, vy = 0, kind = kind, glyph = tostring(number), color = ballColor, live = true}
    end
  end
  solidsLeft, stripesLeft, group, winner = 7, 7, {}, nil
  shotPotted, shotScratch, shotPlayer = {}, false, 1
  shotFirstHit, breakOpen, shotIsBreak, shotOwnRemainingAtStart = nil, true, false, nil
  shotRailAfterHit, shotRailHits = false, {}
  cpuDryShots = 0
  turn, aim, power, state = 1, 0, 5, "aim"
  if mode == "cpu" then
    message = "Your turn. Aim, set power, then SHOOT."
  elseif mode == "cpu_vs_cpu" then
    message = "Computer 1 is preparing the break."
  else
    message = "Player 1: aim and take your shot."
  end
end

local function pockets()
  local topY = tableTop + 1
  local middleY = math.floor((tableTop + tableBottom) / 2) + 1
  return {{tableLeft,topY},{tableLeft,middleY},{tableLeft,tableBottom},
          {tableRight,topY},{tableRight,middleY},{tableRight,tableBottom}}
end

local function isInPocket(x, y)
  for _, p in ipairs(pockets()) do
    local dx, dy = x - p[1], y - p[2]
    if dx*dx + dy*dy < POCKET_CAPTURE_RADIUS^2 then return true end
  end
  return false
end

local function isPocketCell(x, y)
  if x > tableLeft + POCKET_DRAW_RADIUS and x < tableRight - POCKET_DRAW_RADIUS then return false end
  for _, p in ipairs(pockets()) do
    local dx, dy = x - p[1], y - p[2]
    if dx*dx + dy*dy <= POCKET_DRAW_RADIUS^2 then return true end
  end
  return false
end

-- Cast a unit ray to the nearest ball or cushion in the 2D table field.
local function raycast(x, y, dx, dy, ignoredBall)
  local minX, maxX = tableLeft + BALL_HIT_X, tableRight - BALL_HIT_X
  local minY, maxY = tableTop + BALL_HIT_Y, tableBottom - BALL_HIT_Y
  local best = {distance = math.huge, kind = "rail"}
  local function consider(distance, kind, axis, ball)
    if distance and distance > 0.01 and distance < best.distance then
      best = {distance = distance, kind = kind, axis = axis, ball = ball}
    end
  end
  if dx > 0 then consider((maxX-x)/dx, "rail", "x")
  elseif dx < 0 then consider((minX-x)/dx, "rail", "x") end
  if dy > 0 then consider((maxY-y)/dy, "rail", "y")
  elseif dy < 0 then consider((minY-y)/dy, "rail", "y") end

  -- The ray hits the Minkowski-sum ellipse of both visible ball footprints.
  local hitHalfW, hitHalfH = 2 * BALL_HIT_X, 2 * BALL_HIT_Y
  for _, b in ipairs(balls) do
    if b.live and b.kind ~= "cue" and b ~= ignoredBall then
      local mx, my = (x-b.x)/hitHalfW, (y-b.y)/hitHalfH
      local rayX, rayY = dx/hitHalfW, dy/hitHalfH
      local projection = mx*rayX + my*rayY
      local a = rayX*rayX + rayY*rayY
      local c = mx*mx + my*my - 1
      local disc = projection*projection - a*c
      if disc >= 0 then
        local root = math.sqrt(disc)
        local distance = (-projection-root)/a
        if distance <= 0.01 then distance = (-projection+root)/a end
        consider(distance, "ball", nil, b)
      end
    end
  end
  best.x, best.y = x + dx*best.distance, y + dy*best.distance
  if best.kind == "rail" and isInPocket(best.x, best.y) then best.kind = "pocket" end
  return best
end

local function paintRay(x, y, dx, dy, distance, glyph, color)
  local count = math.max(1, math.floor(distance*3))
  local lastX, lastY = -1, -1
  for i = 1, count do
    local t = distance*i/count
    local px, py = math.floor(x+dx*t+0.5), math.floor(y+dy*t+0.5)
    if px ~= lastX or py ~= lastY then
      writeAt(px, py, glyph, color, isPocketCell(px, py) and C.black or bg)
      lastX, lastY = px, py
    end
  end
end

local function traceRay(x, y, dx, dy, ignoredBall, color, glyph, maxBanks)
  local firstHit
  for bank = 0, maxBanks do
    local hit = raycast(x, y, dx, dy, ignoredBall)
    paintRay(x, y, dx, dy, hit.distance, glyph, color)
    if hit.kind == "ball" then
      writeAt(math.floor(hit.x+0.5), math.floor(hit.y+0.5), "+", C.yellow, bg)
      firstHit = firstHit or hit
      return firstHit
    elseif hit.kind == "pocket" then
      local px, py = math.floor(hit.x+0.5), math.floor(hit.y+0.5)
      writeAt(px, py, "o", C.orange, isPocketCell(px, py) and C.black or bg)
      return firstHit
    end
    x, y = hit.x + dx*0.03, hit.y + dy*0.03
    if hit.axis == "x" then dx = -dx else dy = -dy end
  end
  return firstHit
end

local function angleTo(dy, dx)
  if math.atan2 then return math.atan2(dy, dx) end
  if dx > 0 then return math.atan(dy / dx) end
  if dx < 0 and dy >= 0 then return math.atan(dy / dx) + math.pi end
  if dx < 0 then return math.atan(dy / dx) - math.pi end
  if dy > 0 then return math.pi / 2 end
  if dy < 0 then return -math.pi / 2 end
  return 0
end

local function moving()
  for _, b in ipairs(balls) do if b.live and (math.abs(b.vx) + math.abs(b.vy) > 0.08) then return true end end
  return false
end

local function startShot(cue)
  shotPotted, shotScratch, shotPlayer, shotFirstHit = {}, false, turn, nil
  shotIsBreak = breakOpen
  breakOpen = false
  shotRailAfterHit, shotRailHits = false, {}
  shotOwnRemainingAtStart = group[turn] == "solid" and solidsLeft or (group[turn] == "stripe" and stripesLeft or nil)
  -- Eight stages; stage 8 reaches four times the former maximum shot speed.
  local speed = power * 17.5
  cue.vx, cue.vy = math.cos(aim) * speed, math.sin(aim) * speed
  playGameSound("minecraft:block.wood.hit", 1.3 + power * 0.1, 1.4, "hat", 8)
  state = "moving"
end

local function recordRailHit(b)
  if shotFirstHit then shotRailAfterHit = true end
  if shotIsBreak and b.kind ~= "cue" then shotRailHits[b] = true end
end

-- Fixed-step 2D billiards: rolling drag, cushion rebound, ball impulses, and pockets.
local function physics()
  local dt, substeps, edgeX, edgeY, restitution = 0.02, 6, BALL_HIT_X, BALL_HIT_Y, 0.92
  local step = dt / substeps
  for _ = 1, substeps do
    for _, b in ipairs(balls) do
      if b.live then
        b.x, b.y = b.x + b.vx * step, b.y + b.vy * step
        if isInPocket(b.x, b.y) then
          playGameSound("minecraft:block.note_block.basedrum", 0.8, 0.65, "basedrum", 7)
          b.live, b.vx, b.vy = false, 0, 0
          if b.kind == "cue" then shotScratch = true else shotPotted[#shotPotted + 1] = b end
        else
          local minX, maxX = tableLeft + edgeX, tableRight - edgeX
          local minY, maxY = tableTop + edgeY, tableBottom - edgeY
          if b.x < minX then
            recordRailHit(b)
            playGameSound("minecraft:block.wood.hit", 0.8, 0.55, "basedrum", 5)
            b.x, b.vx = minX, math.abs(b.vx) * 0.82
          end
          if b.x > maxX then
            recordRailHit(b)
            playGameSound("minecraft:block.wood.hit", 0.8, 0.55, "basedrum", 5)
            b.x, b.vx = maxX, -math.abs(b.vx) * 0.82
          end
          if b.y < minY then
            recordRailHit(b)
            playGameSound("minecraft:block.wood.hit", 0.8, 0.55, "basedrum", 5)
            b.y, b.vy = minY, math.abs(b.vy) * 0.82
          end
          if b.y > maxY then
            recordRailHit(b)
            playGameSound("minecraft:block.wood.hit", 0.8, 0.55, "basedrum", 5)
            b.y, b.vy = maxY, -math.abs(b.vy) * 0.82
          end
        end
      end
    end

    for i = 1, #balls do
      local a = balls[i]
      if a.live then
        for j = i + 1, #balls do
          local b = balls[j]
          if b.live then
            local dx, dy = b.x-a.x, b.y-a.y
            local pairW, pairH = 2 * BALL_HIT_X, 2 * BALL_HIT_Y
            local scaledX, scaledY = dx/pairW, dy/pairH
            local scaledDistance = math.sqrt(scaledX*scaledX + scaledY*scaledY)
            if scaledDistance < 1 then
              -- Ellipse gradient gives the contact normal in table coordinates.
              local gx, gy = dx/(pairW*pairW), dy/(pairH*pairH)
              local gradientLength = math.sqrt(gx*gx + gy*gy)
              local nx, ny, overlap
              if gradientLength > 0.000001 then
                nx, ny = gx/gradientLength, gy/gradientLength
                overlap = (1-scaledDistance)*scaledDistance/gradientLength
              else
                nx, ny, overlap = 1, 0, pairW
              end
              local closing = (a.vx-b.vx)*nx + (a.vy-b.vy)*ny
              if closing > 0 then
                local volume = math.min(1, math.max(0.25, closing / 60))
                if a.kind == "cue" or b.kind == "cue" then
                  playGameSound("minecraft:block.wood.hit", math.max(0.8, volume), 0.75, "basedrum", 13)
                else
                  playGameSound("minecraft:block.amethyst_block.hit", volume,
                    math.min(1.5, 0.8 + closing / 100), "hat", 18)
                end
                if not shotFirstHit then
                  if a.kind == "cue" and b.kind ~= "cue" then shotFirstHit = b
                  elseif b.kind == "cue" and a.kind ~= "cue" then shotFirstHit = a end
                end
                local impulse = (1 + restitution) * closing / 2
                a.vx, a.vy = a.vx-impulse*nx, a.vy-impulse*ny
                b.vx, b.vy = b.vx+impulse*nx, b.vy+impulse*ny
              end
              a.x, a.y = a.x-nx*overlap/2, a.y-ny*overlap/2
              b.x, b.y = b.x+nx*overlap/2, b.y+ny*overlap/2
            end
          end
        end
      end
    end

    for _, b in ipairs(balls) do
      if b.live then
        local speed = math.sqrt(b.vx*b.vx + b.vy*b.vy)
        -- Stronger rolling resistance shortens long slides, especially after full-power shots.
        local drag = 5 + speed * 0.25
        local slowed = math.max(0, speed - drag*step)
        if speed > 0 then b.vx, b.vy = b.vx*slowed/speed, b.vy*slowed/speed end
        if slowed < 0.10 then b.vx, b.vy = 0, 0 end
      end
    end
  end
end

local function playerName(player)
  if mode == "cpu" then return player == 1 and "You" or "Computer" end
  if mode == "cpu_vs_cpu" then return "Computer " .. player end
  return "Player " .. player
end

local function shootText(player, again)
  if mode == "cpu" and player == 1 then return again and "You shoot again." or "You shoot." end
  return playerName(player) .. (again and " shoots again." or " shoots.")
end

local function pocketedList()
  local numbers = {}
  for _, b in ipairs(shotPotted) do numbers[#numbers + 1] = b.glyph end
  if #numbers == 0 then return "none" end
  return table.concat(numbers, ",")
end

local function spotIsClear(x, y, ignored)
  if x < tableLeft + BALL_HIT_X or x > tableRight - BALL_HIT_X or
     y < tableTop + BALL_HIT_Y or y > tableBottom - BALL_HIT_Y or isInPocket(x, y) then return false end
  for _, b in ipairs(balls) do
    if b.live and b ~= ignored then
      local dx, dy = (b.x-x)/(2*BALL_HIT_X), (b.y-y)/(2*BALL_HIT_Y)
      if dx*dx + dy*dy < 1 then return false end
    end
  end
  return true
end

local function respotEight()
  local eight
  for _, b in ipairs(balls) do if b.kind == "eight" then eight = b; break end end
  if not eight then return end

  local x, y = eightSpotX, eightSpotY
  local found = spotIsClear(x, y, eight)
  for ring = 1, 8 do
    if found then break end
    for dy = -ring, ring do
      if found then break end
      for dx = -ring, ring do
        if math.max(math.abs(dx), math.abs(dy)) == ring then
          local tryX = eightSpotX + dx * BALL_HIT_X
          local tryY = eightSpotY + dy * BALL_HIT_Y
          if spotIsClear(tryX, tryY, eight) then x, y, found = tryX, tryY, true; break end
        end
      end
    end
  end
  eight.live, eight.x, eight.y, eight.vx, eight.vy = true, x, y, 0, 0
end

local function finishShot()
  local player, actor = shotPlayer, playerName(shotPlayer)
  local pottedText = pocketedList()
  local eightPotted, coloredPotted = false, 0
  for _, b in ipairs(shotPotted) do
    if b.kind == "eight" then eightPotted = true
    else coloredPotted = coloredPotted + 1 end
  end
  solidsLeft, stripesLeft = ballCount("solid"), ballCount("stripe")

  local foul
  if shotScratch then
    foul = "scratch"
  elseif not shotFirstHit then
    foul = "no ball hit"
  elseif shotIsBreak and shotFirstHit.kind == "eight" then
    foul = "hit the 8 first"
  elseif not shotIsBreak then
    local required = group[player]
    if required and shotOwnRemainingAtStart == 0 then required = "eight" end
    if required and shotFirstHit.kind ~= required then
      foul = "wrong first hit"
    elseif not required and shotFirstHit.kind == "eight" then
      foul = "hit the 8 first"
    end
  end
  if not foul and shotIsBreak and #shotPotted == 0 then
    local railCount = 0
    for _ in pairs(shotRailHits) do railCount = railCount + 1 end
    if railCount < 4 then foul = "break needs 4 balls to reach rails" end
  elseif not foul and not shotIsBreak and #shotPotted == 0 and not shotRailAfterHit then
    foul = "no rail after contact"
  end

  if shotScratch then
    local cue = balls[1]
    cue.live, cue.x, cue.y, cue.vx, cue.vy = true, cx, cueSpotY, 0, 0
  end

  -- The 8 on the break is spotted again; groups stay open.
  if eightPotted and shotIsBreak then
    respotEight()
    turn = foul and 3-player or player
    local nextText = foul and ("Foul; " .. shootText(turn, false)) or "The 8 was respotted; shoot again."
    message = actor .. " pocketed " .. pottedText .. ". " .. nextText
    return
  end

  if eightPotted then
    local legalEight = not foul and not shotScratch and group[player] ~= nil and shotOwnRemainingAtStart == 0
    winner = legalEight and player or 3-player
    state = "over"
    if legalEight then
      message = actor .. " pocketed " .. pottedText .. " and wins!"
    else
      message = actor .. " pocketed the 8 too early; " .. playerName(winner) .. " wins."
    end
    return
  end

  -- Assign solids/stripes only after an open-table shot is legal; the break stays open.
  if not foul and not shotIsBreak and not group[player] then
    for _, b in ipairs(shotPotted) do
      if b.kind == "solid" or b.kind == "stripe" then
        group[player] = b.kind
        group[3-player] = b.kind == "solid" and "stripe" or "solid"
        break
      end
    end
  end

  local ownPotted = 0
  for _, b in ipairs(shotPotted) do
    if group[player] and b.kind == group[player] then ownPotted = ownPotted + 1 end
  end

  if foul then
    turn = 3-player
    message = actor .. " pocketed " .. pottedText .. ". Foul: " .. foul .. "; " .. shootText(turn, false)
    return
  end

  local keepsTurn = ownPotted > 0 or (shotIsBreak and coloredPotted > 0)
  turn = keepsTurn and player or 3-player
  local status = "Open table."
  if group[player] == "solid" then status = "Solids left: " .. solidsLeft .. "."
  elseif group[player] == "stripe" then status = "Stripes left: " .. stripesLeft .. "." end
  local nextText = shootText(turn, keepsTurn)
  message = actor .. " pocketed " .. pottedText .. ". " .. status .. " " .. nextText
end

local function drawBall(ball)
  local x, y = math.floor(ball.x + 0.5), math.floor(ball.y + 0.5)
  for row = -BALL_HALF_H, BALL_HALF_H do
    local fill = row == 0 and ball.kind == "stripe" and C.white or ball.color
    for col = -BALL_HALF_W, BALL_HALF_W do
      local mask = ballSprite[row][col]
      local cellX, cellY = x + col, y + row
      if mask == 63 then
        writePixels(cellX, cellY, mask, fill, bg)
      elseif mask ~= 0 and cellX >= 1 and cellX <= W and cellY >= 1 and cellY <= H then
        local text, foreground, background = displayBuffer.getLine(cellY)
        local character = text:byte(cellX)
        local foregroundColor = 2^tonumber(foreground:sub(cellX, cellX), 16)
        local backgroundColor = 2^tonumber(background:sub(cellX, cellX), 16)
        local oldMask = character >= 128 and character <= 159 and character - 128 or 0
        local counts = {}
        for pixel = 0, 5 do
          local bit = 2^pixel
          if math.floor(mask / bit) % 2 == 0 then
            local color = math.floor(oldMask / bit) % 2 == 1 and foregroundColor or backgroundColor
            counts[color] = (counts[color] or 0) + 1
          end
        end
        local backdrop, largest = backgroundColor, 0
        for color, count in pairs(counts) do
          if count > largest then backdrop, largest = color, count end
        end
        writePixels(cellX, cellY, mask, fill, backdrop)
      end
    end
  end
end

local function draw()
  displayBuffer.setVisible(false)
  term.setBackgroundColor(C.black); term.setTextColor(C.white); term.clear()
  if state == "menu" then
    drawMenu()
    displayBuffer.setVisible(true)
    return
  end
  writeAt(2,1,"TOUCH POOL",C.white,C.black)
  writeAt(2,2,string.sub(message or "",1,math.max(1,W-2)),C.white,C.black)
  if W >= 40 then writeAt(15,1,"SOL "..solidsLeft.."  STR "..stripesLeft,C.lightGray,C.black) end
  local powerLabel = "POWER: " .. tostring(power) .. "/8"
  writeAt(math.max(2,W-#powerLabel-1),1,powerLabel,C.yellow,C.black)
  -- Rails and felt
  for y=tableTop,tableBottom do
    for x=tableLeft,tableRight do
      local edge = x==tableLeft or x==tableRight or y==tableTop or y==tableBottom
      local fleck = not edge and (x - tableLeft + 3 * (y - tableTop)) % 7 == 0
      term.setCursorPos(x,y)
      term.setBackgroundColor(edge and C.brown or bg)
      term.setTextColor(fleck and C.lime or C.black)
      term.write(fleck and "." or " ")
    end
  end
  for _, p in ipairs(pockets()) do
    for oy = -POCKET_DRAW_RADIUS, POCKET_DRAW_RADIUS do
      for ox = -POCKET_DRAW_RADIUS, POCKET_DRAW_RADIUS do
        local x, y = p[1] + ox, p[2] + oy
        if x >= tableLeft and x <= tableRight and y >= tableTop and y <= tableBottom then
          local outerMask, innerMask = pocketSprite[oy][ox][1], pocketSprite[oy][ox][2]
          local edge = x == tableLeft or x == tableRight or y == tableTop or y == tableBottom
          if innerMask > 0 then
            writePixels(x, y, innerMask, C.black, C.gray)
          else
            writePixels(x, y, outerMask, C.gray, edge and C.brown or bg)
          end
        end
      end
    end
    -- A small highlight on the lower inside edge gives the opening depth.
    local highlightY = math.min(p[2] + 2, tableBottom - 1)
    local highlightX = p[1] == tableLeft and p[1] + 1 or p[1] - 1
    if highlightY <= tableBottom then
      writeAt(highlightX, highlightY, string.char(131), C.gray, C.black)
    end
  end
  if state == "aim" and balls and balls[1] then
    local cue = balls[1]
    local dx, dy = math.cos(aim), math.sin(aim)
    local hit = traceRay(cue.x, cue.y, dx, dy, nil, C.lightGray, ".", 4)
    if hit and hit.ball then
      local ball = hit.ball
      local nx, ny = ball.x-hit.x, ball.y-hit.y
      -- Match the predicted object-ball path to the elliptical hitbox normal.
      nx, ny = nx/((2*BALL_HIT_X)^2), ny/((2*BALL_HIT_Y)^2)
      local length = math.sqrt(nx*nx + ny*ny)
      if length > 0 then
        nx, ny = nx/length, ny/length
        local approach = dx*nx + dy*ny
        if approach > 0 then
          traceRay(ball.x+nx*0.03, ball.y+ny*0.03, nx, ny, ball, C.orange, ":", 2)
          local tx, ty = dx-approach*nx, dy-approach*ny
          local tangent = math.sqrt(tx*tx + ty*ty)
          if tangent > 0.08 then
            traceRay(hit.x-nx*0.03, hit.y-ny*0.03, tx/tangent, ty/tangent, ball, C.cyan, ":", 2)
          end
        end
      end
    end
  end
  -- Place the shadow behind the ball so it stays attached as the ball moves.
  for _, b in ipairs(balls) do
    if b.live then
      local x, y = math.floor(b.x + 0.5), math.floor(b.y + 0.5)
      for row = 1, 2 do
        local shadowY = y + row
        for col = -1, 2 do
          local shadowX = x + col
          local onFelt = shadowX > tableLeft and shadowX < tableRight and shadowY > tableTop and shadowY < tableBottom
          if onFelt and not isPocketCell(shadowX, shadowY) then
            local mask = row == 1 and 48 or 3
            if col == -1 then mask = row == 1 and 32 or 2 end
            if col == 2 then mask = row == 1 and 16 or 1 end
            writePixels(shadowX, shadowY, mask, C.gray, bg)
          end
        end
      end
    end
  end
  for _, b in ipairs(balls) do
    if b.live then drawBall(b) end
  end
  -- Draw labels last so nearby balls cannot cover two-digit numbers like 10 and 11.
  for _, b in ipairs(balls) do
    if b.live then
      local x,y=math.floor(b.x+0.5),math.floor(b.y+0.5)
      local numberColor = b.kind == "stripe" and C.black or ((b.color == C.black or b.color == C.blue or b.color == C.red or b.color == C.purple or b.color == C.brown) and C.white or C.black)
      local labelX = #b.glyph > 1 and x - 1 or x
      local numberBackground = b.kind == "stripe" and C.white or b.color
      writeAt(labelX, y, b.glyph, numberColor, numberBackground)
    end
  end
  local y = tableBottom + 1
  if y <= H then
    button(math.max(2,W-7),y,"MENU",false)
    if state ~= "over" and mode ~= "cpu_vs_cpu" then
      button(2,y,"<",false); button(6,y,">",false); button(10,y,"-",false)
      button(14,y,"+",false); button(18,y,"FIRE",state=="aim")
      writeAt(2,y+1,"Aim "..math.floor(aim*180/math.pi+0.5).." deg   Power "..tostring(power).."/8",C.lightGray,C.black)
      if group[1] then writeAt(2,y+2,"P1: "..group[1].."s",C.white,C.black) end
      if group[2] then writeAt(13,y+2,"P2: "..group[2].."s",C.white,C.black) end
    end
  end
  displayBuffer.setVisible(true)
end

local function cpuTurn()
  local cue = balls[1]
  local targetKind = group[turn]
  if targetKind == "solid" and solidsLeft == 0 or targetKind == "stripe" and stripesLeft == 0 then
    targetKind = "eight"
  end
  local bestAngle, bestScore
  local fallback = {}
  for _, b in ipairs(balls) do
    if b.live and b.kind ~= "cue" and
       ((targetKind and b.kind == targetKind) or (not targetKind and b.kind ~= "eight")) then
      fallback[#fallback + 1] = b
      for _, pocket in ipairs(pockets()) do
        local dx, dy = pocket[1] - b.x, pocket[2] - b.y
        local distance = math.sqrt(dx*dx + dy*dy)
        if distance > 0 then
          local nx, ny = dx / distance, dy / distance
          local pocketHit = raycast(b.x, b.y, nx, ny, b)
          if pocketHit.kind == "pocket" then
            local separation = 1 / math.sqrt((nx / (2*BALL_HIT_X))^2 + (ny / (2*BALL_HIT_Y))^2)
            local aimX, aimY = b.x - nx*separation - cue.x, b.y - ny*separation - cue.y
            local cueDistance = math.sqrt(aimX*aimX + aimY*aimY)
            if cueDistance > 0 then
              local hit = raycast(cue.x, cue.y, aimX / cueDistance, aimY / cueDistance, nil)
              local score = cueDistance + distance
              if hit.ball == b and (not bestScore or score < bestScore) then
                bestAngle, bestScore = angleTo(aimY, aimX), score
              end
            end
          end
        end
      end
    end
  end
  if not bestAngle then
    if #fallback == 0 then
      for _, b in ipairs(balls) do if b.live and b.kind == "eight" then fallback[1] = b; break end end
    end
    if #fallback > 0 then
      local target = fallback[math.random(#fallback)]
      bestAngle = angleTo(target.y - cue.y, target.x - cue.x)
    end
  end
  if bestAngle then
    aim = bestAngle
    if cpuDryShots >= 3 then aim = aim + (math.random() - 0.5) * 0.5 end
  end
  local playerPower = power
  if cpuDryShots >= 3 then power = math.random(3, 8) end
  message = playerName(turn) .. " shoots."
  startShot(cue)
  power = playerPower
end

mode, state, turn, aim, power, message = "", "menu", 1, math.pi / 2, 5, ""
draw()
local menuTimer = os.startTimer(0.25)
local cpuTimer, physicsTimer

local function scheduleComputer()
  if state == "aim" and (mode == "cpu_vs_cpu" or (mode == "cpu" and turn == 2)) then
    cpuTimer = os.startTimer(0.8)
  end
end

local function returnToMenu()
  state = "menu"
  cpuTimer, physicsTimer = nil, nil
  menuFrame = 0
  menuTimer = os.startTimer(0.25)
  draw()
end

while true do
  local ev, side, x, y = os.pullEvent()
  if ev == "timer" and side == physicsTimer then
    physicsTimer = nil
    if state == "moving" then
      physics()
      if moving() then
        physicsTimer = os.startTimer(0.02)
      else
        if mode == "cpu_vs_cpu" or (mode == "cpu" and shotPlayer == 2) then
          cpuDryShots = #shotPotted > 0 and 0 or cpuDryShots + 1
        end
        finishShot()
        if state ~= "over" then state = "aim" end
        scheduleComputer()
      end
      draw()
    end
  elseif ev == "timer" and side == cpuTimer then
    cpuTimer = nil
    if state == "aim" then
      cpuTurn()
      draw()
      physicsTimer = os.startTimer(0.02)
    end
  elseif ev == "timer" and side == menuTimer then
    if state == "menu" then
      menuFrame = menuFrame + 1
      draw()
    end
    menuTimer = os.startTimer(0.25)
  elseif ev == "peripheral" or ev == "peripheral_detach" then
    soundSpeaker, speakerName = findSpeaker()
    soundMessage = nil
    if state == "menu" then draw() end
  elseif ev == "monitor_touch" then
    if state == "menu" then
      if y == 4 and x >= soundButtonX and x < soundButtonX + #soundButtonLabel + 2 then
        if not soundSpeaker then
          soundMessage = "No speaker connected"
        else
          local ok, played = pcall(function() return soundSpeaker.playNote("bell", 2, 18) end)
          if ok and played then
            soundMessage = "Sound sent to " .. speakerName
          else
            soundMessage = "Speaker busy or unavailable"
          end
        end
        draw()
      elseif x >= menuButtonX and x < menuButtonX + menuButtonW and
         y >= menuButton1Y and y <= menuButton1Y + 2 then
        mode = "cpu"
        setup()
        draw()
      elseif x >= menuButtonX and x < menuButtonX + menuButtonW and
             y >= menuButton2Y and y <= menuButton2Y + 2 then
        mode = "two"
        setup()
        draw()
      elseif x >= menuButtonX and x < menuButtonX + menuButtonW and
             y >= menuButton3Y and y <= menuButton3Y + 2 then
        mode = "cpu_vs_cpu"
        setup()
        draw()
        scheduleComputer()
      end -- menu buttons
    elseif y == H and x >= math.max(2,W-7) then
      returnToMenu()
    elseif state == "aim" and not moving() and mode ~= "cpu_vs_cpu" and
           not (mode == "cpu" and turn == 2) then
      local controlsY = tableBottom + 1
      if x > tableLeft and x < tableRight and y > tableTop and y < tableBottom then
        local cue = balls[1]
        aim = angleTo(y - cue.y, x - cue.x)
        message = "Aim set. Tap SHOOT when ready."
        draw()
      elseif y == controlsY then
        if x <= 5 then
          aim = aim - math.pi/12
        elseif x <= 9 then
          aim = aim + math.pi/12
        elseif x <= 13 then
          power = math.max(1, power - 1)
        elseif x <= 17 then
          power = math.min(8, power + 1)
        else
          local cue = balls[1]
          startShot(cue)
          draw()
          physicsTimer = os.startTimer(0.02)
        end
        draw()
      end -- aim controls row
    end -- current game state
  end -- monitor touch event
end -- main event loop
