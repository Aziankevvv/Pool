-- Touch Pool for ComputerCraft / CC:Tweaked
-- Save as pool.lua and run: pool

local monitor
for _, name in ipairs(peripheral.getNames()) do
  if peripheral.getType(name) == "monitor" then
    monitor = peripheral.wrap(name)
    break
  end
end
if not monitor then
  print("Connect a monitor directly to the computer and run pool again.")
  return
end

monitor.setTextScale(0.5)
local oldTerm = term.redirect(monitor)
local W, H = monitor.getSize()
local C = colors
local bg = C.green
local tableTop, tableBottom = 3, H - 1
local tableSpan = tableBottom - tableTop
local tableWidth = math.min(W - 6, math.max(16, math.floor(tableSpan * 1.15)))
local tableLeft = math.floor((W - tableWidth) / 2)
local tableRight = tableLeft + tableWidth
-- Ball sprites use a 4x3 ASCII-safe rounded shape made from colored terminal cells.
local BALL_R = 1
local balls, mode, turn, aim, power, state, message
local solidsLeft, stripesLeft, group, winner
local shotPotted, shotScratch, shotPlayer = {}, false, 1
local cx, cy = math.floor((tableLeft + tableRight) / 2), math.floor((tableTop + tableBottom) / 2)

local function writeAt(x, y, s, fg, back)
  if y < 1 or y > H then return end
  term.setCursorPos(math.max(1, x), y)
  if fg then term.setTextColor(fg) end
  if back then term.setBackgroundColor(back) end
  term.write(s)
end

local function button(x, y, label, active)
  local s = "[" .. label .. "]"
  writeAt(x, y, s, active and C.black or C.white, active and C.yellow or C.gray)
end

local function ballCount(kind)
  local n = 0
  for _, b in ipairs(balls) do if b.kind == kind and b.live then n = n + 1 end end
  return n
end

local function setup()
  balls = {}
  local usableW, usableH = tableRight - tableLeft - 4, tableBottom - tableTop - 2
  cx, cy = math.floor((tableLeft + tableRight) / 2), math.floor((tableTop + tableBottom) / 2)
  -- The cue ball is alone at the head spot; the triangle sits at the foot end.
  -- Place the cue ball at the head spot, safely outside the head pocket's capture radius.
  balls[#balls + 1] = {x = cx, y = tableTop + BALL_R + 0.5, vx = 0, vy = 0, kind = "cue", glyph = "0", color = C.white, live = true}
  local rowGap, colGap = 2.0 * BALL_R, 2.4 * BALL_R
  local sx = cx
  -- Leave one clear character row between the back of the rack and the foot cushion.
  local sy = tableBottom - BALL_R - 1 - 4 * rowGap
  local palette = {C.yellow,C.red,C.orange,C.blue,C.magenta,C.cyan,C.lime,C.black,C.purple,C.pink,C.lightBlue,C.brown,C.white,C.gray,C.lightGray}
  local rackNumbers = {1, 9, 2, 3, 8, 10, 11, 4, 12, 5, 6, 13, 7, 14, 15}
  for row = 1, 5 do
    for col = 1, row do
      local number = rackNumbers[#balls]
      local kind = number == 8 and "eight" or (number < 8 and "solid" or "stripe")
      balls[#balls + 1] = {x = sx + (col - (row + 1) / 2) * colGap, y = sy + (row - 1) * rowGap,
        vx = 0, vy = 0, kind = kind, glyph = tostring(number), color = palette[number], live = true}
    end
  end
  solidsLeft, stripesLeft, group, winner = 7, 7, {}, nil
  shotPotted, shotScratch, shotPlayer = {}, false, 1
  turn, aim, power, state = 1, 0, 5, "aim"
  message = mode == "cpu" and "Your turn. Aim, set power, then SHOOT." or "Player 1: aim and take your shot."
end

local function pockets()
  local my = math.floor((tableTop + tableBottom) / 2)
  return {{tableLeft,tableTop},{tableLeft,my},{tableLeft,tableBottom},
          {tableRight,tableTop},{tableRight,my},{tableRight,tableBottom}}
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
  for _, b in ipairs(balls) do if b.live and (math.abs(b.vx) + math.abs(b.vy) > 0.025) then return true end end
  return false
end

local function nearestPocket(b)
  for _, p in ipairs(pockets()) do
    local dx, dy = b.x - p[1], b.y - p[2]
    local capture = 2 * BALL_R + 0.6
    if dx * dx + dy * dy < capture * capture then return true end
  end
  return false
end

local function startShot(cue)
  shotPotted, shotScratch, shotPlayer = {}, false, turn
  local speed = power * 7
  cue.vx, cue.vy = math.cos(aim) * speed, math.sin(aim) * speed
  state = "moving"
end

-- Fixed-step 2D billiards: rolling drag, cushion rebound, ball impulses, and pockets.
local function physics()
  local dt, substeps, radius, edgeX, edgeY, restitution = 0.02, 6, 0.8 * BALL_R, 2 * BALL_R, BALL_R, 0.92
  local step = dt / substeps
  for _ = 1, substeps do
    for _, b in ipairs(balls) do
      if b.live then
        b.x, b.y = b.x + b.vx * step, b.y + b.vy * step
        if nearestPocket(b) then
          b.live, b.vx, b.vy = false, 0, 0
          if b.kind == "cue" then shotScratch = true else shotPotted[#shotPotted + 1] = b end
        else
          local minX, maxX = tableLeft + edgeX, tableRight - edgeX
          local minY, maxY = tableTop + edgeY, tableBottom - edgeY
          if b.x < minX then b.x, b.vx = minX, math.abs(b.vx) * 0.82 end
          if b.x > maxX then b.x, b.vx = maxX, -math.abs(b.vx) * 0.82 end
          if b.y < minY then b.y, b.vy = minY, math.abs(b.vy) * 0.82 end
          if b.y > maxY then b.y, b.vy = maxY, -math.abs(b.vy) * 0.82 end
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
            local d2 = dx*dx + dy*dy
            local diameter = radius * 2
            if d2 > 0 and d2 < diameter*diameter then
              local d = math.sqrt(d2); local nx, ny = dx/d, dy/d
              local closing = (a.vx-b.vx)*nx + (a.vy-b.vy)*ny
              if closing > 0 then
                local impulse = (1 + restitution) * closing / 2
                a.vx, a.vy = a.vx-impulse*nx, a.vy-impulse*ny
                b.vx, b.vy = b.vx+impulse*nx, b.vy+impulse*ny
              end
              local overlap = (diameter-d)/2
              a.x, a.y = a.x-nx*overlap, a.y-ny*overlap
              b.x, b.y = b.x+nx*overlap, b.y+ny*overlap
            end
          end
        end
      end
    end

    for _, b in ipairs(balls) do
      if b.live then
        local speed = math.sqrt(b.vx*b.vx + b.vy*b.vy)
        local slowed = math.max(0, speed - 1.35*step)
        if speed > 0 then b.vx, b.vy = b.vx*slowed/speed, b.vy*slowed/speed end
        if slowed < 0.035 then b.vx, b.vy = 0, 0 end
      end
    end
  end
end

local function finishShot()
  local player, ownPotted, eightPotted = shotPlayer, 0, false
  for _, b in ipairs(shotPotted) do
    if b.kind == "solid" then solidsLeft = solidsLeft - 1 end
    if b.kind == "stripe" then stripesLeft = stripesLeft - 1 end
    if b.kind == "eight" then eightPotted = true end
    if group[player] == b.kind then ownPotted = ownPotted + 1 end
  end
  if not group[player] then
    for _, b in ipairs(shotPotted) do
      if b.kind == "solid" or b.kind == "stripe" then
        group[player] = b.kind
        group[3-player] = b.kind == "solid" and "stripe" or "solid"
        ownPotted = ownPotted + 1
        message = "Player " .. player .. " is " .. b.kind .. "s."
        break
      end
    end
  end
  if shotScratch then
    local cue = balls[1]
    cue.live, cue.x, cue.y, cue.vx, cue.vy = true, cx, tableTop + BALL_R + 0.5, 0, 0
  end
  if eightPotted then
    local remaining = group[player] == "solid" and solidsLeft or (group[player] == "stripe" and stripesLeft or 1)
    winner = remaining == 0 and not shotScratch and player or 3-player
    state, message = "over", "Player " .. winner .. " wins! The 8 ball was potted."
    return
  end
  if shotScratch or ownPotted == 0 then
    turn = 3-player
    message = shotScratch and "Scratch! Cue ball returned. Player " .. turn .. " plays." or "No ball potted. Player " .. turn .. " plays."
  else
    turn = player
    message = "Player " .. player .. " plays again."
  end
end

local function draw()
  term.setBackgroundColor(C.black); term.setTextColor(C.white); term.clear()
  writeAt(2,1,"TOUCH POOL",C.white,C.black)
  if state == "menu" then
    writeAt(2,3,"Choose a game mode:",C.white,C.black)
    button(3,5,"VS COMPUTER",false); button(3,7,"2 PLAYERS",false)
    writeAt(2,10,"Touch a button to start.",C.lightGray,C.black)
    return
  end
  writeAt(2,2,(message or "") .. "  PWR " .. tostring(power),C.white,C.black)
  if state == "over" then button(math.max(2,W-13),H-2,"MENU",false) end
  -- Rails and felt
  for y=tableTop,tableBottom do
    for x=tableLeft,tableRight do
      local edge = x==tableLeft or x==tableRight or y==tableTop or y==tableBottom
      term.setCursorPos(x,y); term.setBackgroundColor(edge and C.brown or bg); term.setTextColor(C.black); term.write(" ")
    end
  end
  for _, p in ipairs(pockets()) do
    for oy = -1, 1 do
      for ox = -1, 1 do
        local x, y = p[1] + ox, p[2] + oy
        if x >= tableLeft and x <= tableRight and y >= tableTop and y <= tableBottom then
          writeAt(x, y, " ", C.black, C.black)
        end
      end
    end
  end
  if state == "aim" and balls and balls[1] then
    local cue = balls[1]
    local px, py = cue.x, cue.y
    local dx, dy = math.cos(aim), math.sin(aim)
    local lastX, lastY = -1, -1
    for step = 1, math.max(W, H) * 8 do
      px, py = px + dx*0.25, py + dy*0.25
      if px <= tableLeft+0.5 or px >= tableRight-0.5 then dx = -dx end
      if py <= tableTop+0.5 or py >= tableBottom-0.5 then dy = -dy end
      local x, y = math.floor(px+0.5), math.floor(py+0.5)
      if x ~= lastX or y ~= lastY then
        writeAt(x, y, ".", C.lightGray, bg)
        lastX, lastY = x, y
      end
      local hit = false
      for i = 2, #balls do
        local b = balls[i]
        if b.live then
          local bx, by = px-b.x, py-b.y
          local reach = BALL_R + 0.15
          if bx*bx + by*by < reach*reach then hit = true; break end
        end
      end
      if hit then break end
    end
  end
  for _, b in ipairs(balls) do
    if b.live then
      local x,y=math.floor(b.x+0.5),math.floor(b.y+0.5)
      local outline = b.color == C.black and C.gray or C.black
      writeAt(x - 1, y - 1, " ", C.black, b.color)
      writeAt(x,     y - 1, " ", C.black, b.color)
      writeAt(x - 1, y + 1, " ", C.black, b.color)
      writeAt(x,     y + 1, " ", C.black, b.color)
      writeAt(x - 2, y, "#", outline, b.color)
      writeAt(x - 1, y, " ", C.black, b.color)
      writeAt(x,     y, " ", C.black, b.color)
      writeAt(x + 1, y, "#", outline, b.color)
    end
  end
  -- Draw labels last so nearby balls cannot cover two-digit numbers like 10 and 11.
  for _, b in ipairs(balls) do
    if b.live then
      local x,y=math.floor(b.x+0.5),math.floor(b.y+0.5)
      local numberColor = (b.color == C.black or b.color == C.blue or b.color == C.red or b.color == C.purple or b.color == C.brown) and C.white or C.black
      local labelX = #b.glyph > 1 and x - 1 or x
      writeAt(labelX, y, b.glyph, numberColor, b.color)
    end
  end
  local y = tableBottom + 1
  if y <= H then
    button(2,y,"< AIM",false); button(9,y,"AIM >",false); button(16,y,"- PWR",false)
    button(23,y,"+ PWR",false); button(math.max(2,W-10),y,"SHOOT",state=="aim")
    writeAt(2,y+1,"Aim "..math.floor(aim*180/math.pi+0.5).." deg   Power "..math.floor(power*10)/10,C.lightGray,C.black)
    if group[1] then writeAt(2,y+2,"P1: "..group[1].."s",C.white,C.black) end
    if group[2] then writeAt(13,y+2,"P2: "..group[2].."s",C.white,C.black) end
  end
end

local function cpuTurn()
  sleep(0.8)
  local cue = balls[1]
  local target
  for _, b in ipairs(balls) do if b.live and b.kind ~= "cue" and b.kind ~= "eight" then target=b; break end end
  if not target then for _, b in ipairs(balls) do if b.live and b.kind=="eight" then target=b end end end
  if target then
    local dy, dx = target.y-cue.y, target.x-cue.x
    aim = angleTo(dy, dx)
  end
  startShot(cue); draw()
  while moving() do physics(); draw(); sleep(0.02) end
  finishShot()
  draw()
  if mode == "cpu" and turn == 2 and state ~= "over" then return cpuTurn() end
  if state ~= "over" then state="aim" end
  if turn == 1 and state ~= "over" then message="Your turn. Aim, set power, then SHOOT." end
end

mode, state, turn, aim, power, message = "", "menu", 1, math.pi / 2, 5, ""
draw()
while true do
  local ev, side, x, y = os.pullEvent()
  if ev == "monitor_touch" then
    if state == "menu" then
      if y >= 5 and y <= 5 then mode="cpu"; setup(); draw()
      elseif y >= 7 and y <= 7 then mode="two"; setup(); draw() end
    elseif state == "over" then
      if y >= H-2 then state="menu"; draw() end
    elseif state == "aim" and not moving() then
      local controlsY=tableBottom+1
      if x > tableLeft and x < tableRight and y > tableTop and y < tableBottom then
        local cue = balls[1]
        aim = angleTo(y - cue.y, x - cue.x)
        message = "Aim set. Tap SHOOT when ready."
        draw()
      elseif y == controlsY then
        if x <= 7 then aim=aim-math.pi/12
        elseif x <= 14 then aim=aim+math.pi/12
        elseif x <= 21 then power=math.max(1,power-0.5)
        elseif x <= W-11 then power=math.min(5,power+0.5)
        else
          local cue=balls[1]; startShot(cue); draw()
          while moving() do physics(); draw(); sleep(0.02) end
          finishShot()
          if mode=="cpu" and turn==2 and state~="over" then cpuTurn() end
          if state~="over" then state="aim" end
        end
        draw()
      end
    end
  end
end
