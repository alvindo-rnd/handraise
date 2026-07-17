-- CIDOO V65 knob -> scroll wheel
-- Karabiner maps the knob (CIDOO only) to F18 (clockwise) / F19 (counter-clockwise).
-- This tap swallows those keys and posts real scroll events instead.
-- Scroll is targeted at the FOCUSED element (like keyboard input), not the
-- element under the mouse pointer — so the highlighted Ghostty split scrolls.

local F18 = 79
local F19 = 80
local LINES_PER_DETENT = 1

-- Center of the focused UI element (AX), falling back to the focused window,
-- then to the pointer. Cached briefly so fast knob spins don't hammer the AX API.
local cachedPoint = nil
local cachedAt = 0
local function focusedPoint()
  local now = hs.timer.secondsSinceEpoch()
  -- Short TTL: long enough to spare the AX API during a fast spin, short enough
  -- that a keyboard split-switch followed by a knob turn doesn't reuse the
  -- previous split's point.
  if cachedPoint and (now - cachedAt) < 0.1 then
    return cachedPoint
  end

  local point = nil
  local app = hs.application.frontmostApplication()
  if app then
    local axapp = hs.axuielement.applicationElement(app)
    local focused = axapp and axapp:attributeValue("AXFocusedUIElement")
    local frame = focused and focused:attributeValue("AXFrame")
    if frame and frame.w and frame.w > 0 then
      point = { x = frame.x + frame.w / 2, y = frame.y + frame.h / 2 }
    end
  end
  if not point then
    local win = hs.window.focusedWindow()
    if win then
      local f = win:frame()
      point = { x = f.x + f.w / 2, y = f.y + f.h / 2 }
    end
  end
  if not point then
    point = hs.mouse.absolutePosition()
  end

  cachedPoint = point
  cachedAt = now
  return point
end

local lastPoint = nil
local NUDGE_DELAY = 0.03 -- seconds; lets Ghostty register the new hover before we scroll

local function scrollAt(point, lines)
  local e = hs.eventtap.event.newScrollEvent({ 0, lines }, {}, "line")
  e:location(point) -- helps native scroll views; Ghostty ignores it
  e:post()
end

local function postScroll(lines)
  local point = focusedPoint()
  -- Ghostty is GPU-rendered, not a native scroll view: it picks which split to
  -- scroll from the real pointer position and only refreshes that target when it
  -- sees an actual mouse-move event. So when the focused split changes, warp the
  -- real pointer into it and post a mouseMoved — but the scroll must NOT ride
  -- right behind the move: posted sub-millisecond apart, Ghostty hasn't updated
  -- its hovered-split target yet and the first detent still scrolls the OLD split
  -- (the "first turn does nothing, then I shuffle and it works" bug). So on a
  -- change we delay the scroll a beat; once the pointer is parked in the split,
  -- later detents scroll immediately with no delay.
  local changed = not (lastPoint
    and math.abs(point.x - lastPoint.x) < 2
    and math.abs(point.y - lastPoint.y) < 2)
  lastPoint = point
  if changed then
    hs.mouse.absolutePosition(point)
    hs.eventtap.event.newMouseEvent(hs.eventtap.event.types.mouseMoved, point):post()
    hs.timer.doAfter(NUDGE_DELAY, function() scrollAt(point, lines) end)
  else
    scrollAt(point, lines)
  end
end

knobScrollTap = hs.eventtap.new(
  { hs.eventtap.event.types.keyDown, hs.eventtap.event.types.keyUp },
  function(e)
    local code = e:getKeyCode()
    if code == F18 then
      if e:getType() == hs.eventtap.event.types.keyDown then
        postScroll(-LINES_PER_DETENT) -- clockwise: scroll down
      end
      return true -- swallow the F18 keystroke
    elseif code == F19 then
      if e:getType() == hs.eventtap.event.types.keyDown then
        postScroll(LINES_PER_DETENT) -- counter-clockwise: scroll up
      end
      return true -- swallow the F19 keystroke
    end
    return false
  end
)
knobScrollTap:start()

hs.notify.new({ title = "Knob scroll active", informativeText = "CIDOO knob scrolls the focused split/window" }):send()
