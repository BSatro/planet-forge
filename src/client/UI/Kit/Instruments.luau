--!strict
-- Instruments — HYPERNOVA UI 4.0. Holographic instrument widgets built around the player's planet:
-- a segmented DNA ring (4 x 80 deg arcs, 20 segments of 5 points), compact mini arc gauges (phone), a stage
-- orbit with stage nodes, and leader lines. Presentation only: values come from EvolutionClient through the
-- panels. Animation loops run only while the widget is visible and a delta preview is active.
local RunService = game:GetService("RunService")
local Theme = require(script.Parent.Theme)
local C = require(script.Parent.Components)
local Motion = require(script.Parent.Motion)

local Col = Theme.Color
local Instruments = {}

local DNA_ORDER = { "Temperature", "Water", "Life", "CosmicEnergy" }
Instruments.DNA_ORDER = DNA_ORDER
-- arc centres, degrees clockwise from 12 o'clock: NW Temperature, NE Water, SE Life, SW CosmicEnergy
local ARC_CENTER = { Temperature = -45, Water = 45, Life = 135, CosmicEnergy = 225 }
Instruments.ARC_CENTER = ARC_CENTER
local SEGMENTS, SPAN = 20, 80

local Prefs = require(script.Parent.Prefs)
local function reducedMotion(): boolean
	return Prefs.reducedMotion() == true
end

-- point on a circle of radius r around the centre of the parent, angle in degrees clockwise from top
local function polar(r: number, deg: number): UDim2
	local a = math.rad(deg)
	return UDim2.new(0.5, math.sin(a) * r, 0.5, -math.cos(a) * r)
end
Instruments.polar = polar

-- a 1 px line between two offsets measured from the parent's centre
function Instruments.line(parent: Instance, x0: number, y0: number, x1: number, y1: number, color: Color3, transparency: number?, z: number?): Frame
	local dx, dy = x1 - x0, y1 - y0
	local len = math.sqrt(dx * dx + dy * dy)
	return C.make("Frame", {
		Name = "Leader",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, (x0 + x1) / 2, 0.5, (y0 + y1) / 2),
		Size = UDim2.fromOffset(len, 1),
		Rotation = math.deg(math.atan2(dy, dx)),
		BackgroundColor3 = color,
		BackgroundTransparency = transparency or 0.5,
		BorderSizePixel = 0,
		ZIndex = z or 2,
		Parent = parent,
	})
end

----------------------------------------------------------------------------------------------------
-- DNA ring
export type DnaRing = {
	Instance: Frame,
	set: (self: DnaRing, values: { [string]: number }, delta: { [string]: number }?, animate: boolean?) -> (),
	setRadius: (self: DnaRing, r: number, thick: number?) -> (),
	arcPoint: (self: DnaRing, id: string, extra: number?) -> Vector2,
	setVisible: (self: DnaRing, on: boolean) -> (),
	destroy: (self: DnaRing) -> (),
}

function Instruments.dnaRing(p: { parent: Instance, radius: number, thick: number?, z: number? }): DnaRing
	local holder = C.make("Frame", { Name = "DnaRing", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = p.z or 3, Parent = p.parent })
	local self: any = { Instance = holder, radius = p.radius, thick = p.thick or 8, segs = {}, values = {}, delta = {}, shown = {} }
	for _, id in DNA_ORDER do
		local list = {}
		for i = 1, SEGMENTS do
			local f = C.make("Frame", { Name = id .. "_" .. i, AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, BackgroundColor3 = Col.Ghost, ZIndex = p.z or 3, Parent = holder })
			local st = C.make("UIStroke", { Thickness = 1.5, Color = Col.Starlight, Enabled = false, ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Parent = f })
			table.insert(list, { f = f, st = st })
		end
		self.segs[id] = list
		self.shown[id] = 0
	end
	local pulse: RBXScriptConnection? = nil

	local function place()
		local r, th = self.radius, self.thick
		local stepDeg = SPAN / SEGMENTS
		local segLen = math.max(3, r * math.rad(stepDeg) * 0.72)
		for id, list in self.segs do
			local c0 = ARC_CENTER[id] - SPAN / 2 + stepDeg / 2
			for i, s in list do
				local deg = c0 + (i - 1) * stepDeg
				s.f.Position = polar(r, deg)
				s.f.Size = UDim2.fromOffset(segLen, th)
				s.f.Rotation = deg
			end
		end
	end

	local function paint(t: number)
		local anyDelta = false
		local focus = false
		for _, id in DNA_ORDER do
			if (self.delta[id] or 0) ~= 0 then
				focus = true
			end
		end
		local blink = if reducedMotion() then 0.15 else 0.15 + 0.55 * (0.5 + 0.5 * math.sin(t * math.pi * 2 / 0.8))
		for _, id in DNA_ORDER do
			local hue = Theme.Dna[id] or Col.Cyan
			local v = math.clamp(self.shown[id] or 0, 0, 100)
			local d = self.delta[id] or 0
			local after = math.clamp(v + d, 0, 100)
			local filled = math.floor(v / 5 + 0.5)
			-- any non-zero delta marks at least one segment (a -2 must not round away)
			local filledAfter = if d > 0 then math.max(filled + 1, math.floor(after / 5 + 0.5)) elseif d < 0 then math.min(filled - 1, math.floor(after / 5 + 0.5)) else filled
			filledAfter = math.clamp(filledAfter, 0, SEGMENTS)
			local dim = focus and d == 0
			for i, s in self.segs[id] do
				local on = i <= filled
				local gain = d > 0 and i > filled and i <= filledAfter
				local loss = d < 0 and i > filledAfter and i <= filled
				s.f.BackgroundColor3 = if gain then Col.Starlight elseif on then hue else Col.Ghost
				s.f.BackgroundTransparency = math.min(1, (if gain then 0.45 elseif on then (if loss then 0.55 else 0) else 0.25) + (if dim then 0.6 else 0))
				if gain or loss then
					anyDelta = true
					s.st.Enabled = true
					s.st.Color = if gain then Col.Starlight else Col.Danger
					s.st.Transparency = blink
				else
					s.st.Enabled = false
				end
			end
		end
		return anyDelta
	end

	local function syncPulse()
		local want = holder.Visible and holder:IsDescendantOf(game) and next(self.delta) ~= nil and not reducedMotion()
		if want and not pulse then
			pulse = RunService.RenderStepped:Connect(function()
				if not holder.Visible then
					return
				end
				if not paint(os.clock()) and pulse then
					pulse:Disconnect()
					pulse = nil
				end
			end)
		elseif not want and pulse then
			pulse:Disconnect()
			pulse = nil
		end
	end

	function self:set(values: { [string]: number }, delta: { [string]: number }?, animate: boolean?)
		local clean = {}
		for id, v in delta or {} do
			if v ~= 0 then
				clean[id] = v
			end
		end
		self.delta = clean
		for _, id in DNA_ORDER do
			local target = values[id] or 0
			local from = self.values[id]
			self.values[id] = target
			if animate and from and from ~= target and not reducedMotion() then
				-- arcs sweep to the new value (0.6 s, Quint Out) after a server-confirmed change
				local nv = Instance.new("NumberValue")
				nv.Value = from
				nv.Changed:Connect(function(x)
					self.shown[id] = x
					paint(os.clock())
				end)
				local tw = Motion.tween(nv, 0.6, { Value = target }, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, "dna_" .. id)
				task.delay(0.65, function()
					self.shown[id] = target
					nv:Destroy()
					paint(os.clock())
				end)
				local _ = tw
			else
				self.shown[id] = target
			end
		end
		paint(os.clock())
		syncPulse()
	end

	-- sweep every arc from empty (Lab open); 0.06 s stagger
	function self:sweepIn()
		if reducedMotion() then
			return
		end
		local targets = table.clone(self.values)
		for k, id in DNA_ORDER do
			self.values[id] = 0
			self.shown[id] = 0
			task.delay((k - 1) * 0.06, function()
				local vals = table.clone(self.values)
				vals[id] = targets[id] or 0
				local keep = self.delta
				self:set(vals, keep, true)
			end)
		end
		paint(os.clock())
	end

	function self:setRadius(r: number, thick: number?)
		self.radius = r
		self.thick = thick or self.thick
		place()
	end

	-- outer end of an arc's middle, offset from the ring centre (for leader lines)
	function self:arcPoint(id: string, extra: number?): Vector2
		local a = math.rad(ARC_CENTER[id] or 0)
		local r = self.radius + (extra or 0)
		return Vector2.new(math.sin(a) * r, -math.cos(a) * r)
	end

	function self:setVisible(on: boolean)
		holder.Visible = on
		syncPulse()
	end

	function self:destroy()
		if pulse then
			pulse:Disconnect()
		end
		holder:Destroy()
	end

	place()
	paint(0)
	return self :: DnaRing
end

----------------------------------------------------------------------------------------------------
-- Mini arc gauge (phone strip): 270 deg, 12 segments, value in the middle
export type MiniArc = { Instance: Frame, set: (self: MiniArc, value: number, delta: number?) -> () }

function Instruments.miniArc(p: { parent: Instance, size: number, color: Color3, label: string, order: number? }): MiniArc
	local box = C.make("Frame", { Name = "Mini_" .. p.label, BackgroundTransparency = 1, Size = UDim2.fromOffset(p.size, p.size), LayoutOrder = p.order or 0, Parent = p.parent })
	local n, span = 12, 270
	local r = p.size / 2 - 4
	local segs = {}
	for i = 1, n do
		local deg = -span / 2 + (i - 0.5) * span / n
		table.insert(segs, C.make("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = polar(r, deg), Size = UDim2.fromOffset(math.max(3, r * math.rad(span / n) * 0.7), 4), Rotation = deg, BorderSizePixel = 0, BackgroundColor3 = Col.Ghost, Parent = box }))
	end
	local val = C.text({ text = "0", size = 14, font = Theme.Font.Bold, align = Enum.TextXAlignment.Center, parent = box, dims = UDim2.new(1, 0, 0, 16) })
	val.AnchorPoint = Vector2.new(0.5, 0.5)
	val.Position = UDim2.fromScale(0.5, 0.46)
	val.RichText = true
	local lab = C.text({ text = p.label, size = 11, font = Theme.Font.Bold, color = Col.TextMute, align = Enum.TextXAlignment.Center, parent = box, dims = UDim2.new(1, 0, 0, 12) })
	lab.RichText = true
	lab.AnchorPoint = Vector2.new(0.5, 1)
	lab.Position = UDim2.new(0.5, 0, 1, 2)
	local self: any = { Instance = box }
	function self:set(value: number, delta: number?)
		local d = delta or 0
		local after = math.clamp(value + d, 0, 100)
		local f = math.floor(value / 100 * n + 0.5)
		local fa = math.clamp(if d > 0 then math.max(f + 1, math.floor(after / 100 * n + 0.5)) elseif d < 0 then math.min(f - 1, math.floor(after / 100 * n + 0.5)) else f, 0, n)
		for i, s in segs do
			local on = i <= f
			local gain = d > 0 and i > f and i <= fa
			local loss = d < 0 and i > fa and i <= f
			s.BackgroundColor3 = if gain then Col.Starlight elseif loss then Col.Danger elseif on then p.color else Col.Ghost
			s.BackgroundTransparency = if gain then 0.35 elseif on or loss then 0 else 0.25
		end
		val.Text = tostring(value)
		lab.Text = if d ~= 0 then string.format("<font color=\"#%s\">%s%d</font>", (if d > 0 then Col.Success else Col.Danger):ToHex(), if d > 0 then "+" else "−", math.abs(d)) else p.label
		lab.TextColor3 = Col.TextMute
	end
	return self :: MiniArc
end

----------------------------------------------------------------------------------------------------
-- Stage orbit: a thin ring with one node per evolution stage (past cyan, current starlight, future ghost)
export type StageOrbit = { Instance: Frame, set: (self: StageOrbit, stage: number) -> (), setRadius: (self: StageOrbit, r: number) -> () }

function Instruments.stageOrbit(p: { parent: Instance, radius: number, count: number, fromDeg: number?, toDeg: number?, z: number? }): StageOrbit
	local holder = C.make("Frame", { Name = "StageOrbit", BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), ZIndex = p.z or 2, Parent = p.parent })
	local ring = C.make("ImageLabel", { Name = "Ring", BackgroundTransparency = 1, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Image = Theme.Art.hn.ringThin, ImageColor3 = Col.CyanDim, ImageTransparency = 0.72, ZIndex = p.z or 2, Parent = holder })
	local nodes = {}
	for i = 1, p.count do
		local nd = C.make("Frame", { Name = "Stage" .. (i - 1), AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, Size = UDim2.fromOffset(9, 9), Rotation = 45, BackgroundColor3 = Col.Ghost, ZIndex = (p.z or 2) + 1, Parent = holder })
		local st = C.make("UIStroke", { Thickness = 1, Color = Col.Starlight, Transparency = 1, Parent = nd })
		table.insert(nodes, { f = nd, st = st })
	end
	local self: any = { Instance = holder, radius = p.radius }
	local a0, a1 = p.fromDeg or -40, p.toDeg or 40
	function self:setRadius(r: number)
		self.radius = r
		ring.Size = UDim2.fromOffset(r * 2, r * 2)
		for i, nd in nodes do
			local t = if #nodes > 1 then (i - 1) / (#nodes - 1) else 0.5
			nd.f.Position = polar(r, a0 + (a1 - a0) * t)
		end
	end
	function self:set(stage: number)
		for i, nd in nodes do
			local s = i - 1
			nd.f.BackgroundColor3 = if s < stage then Col.Cyan elseif s == stage then Col.Starlight else Col.Ghost
			nd.f.Size = if s == stage then UDim2.fromOffset(13, 13) else UDim2.fromOffset(9, 9)
			nd.st.Transparency = if s == stage then 0.2 else 1
		end
	end
	self:setRadius(p.radius)
	return self :: StageOrbit
end

----------------------------------------------------------------------------------------------------
-- Orbital progress ring (HUD planet widget): 360 deg of segments = progress to the next stage, plus one notch
-- per evolution stage on the outer edge (past cyan, current starlight, future ghost). Sweeps on change.
export type OrbitRing = { Instance: Frame, set: (self: OrbitRing, frac: number, stage: number, stages: number) -> () }

function Instruments.orbitRing(p: { parent: Instance, size: number, segments: number?, color: Color3?, z: number? }): OrbitRing
	local box = C.make("Frame", { Name = "OrbitRing", BackgroundTransparency = 1, Size = UDim2.fromOffset(p.size, p.size), ZIndex = p.z or 3, Parent = p.parent })
	local n = p.segments or 36
	local r = p.size / 2 - 5
	local segs = {}
	for i = 1, n do
		local deg = (i - 0.5) * 360 / n
		table.insert(segs, C.make("Frame", { AnchorPoint = Vector2.new(0.5, 0.5), Position = polar(r, deg), Size = UDim2.fromOffset(math.max(2, r * math.rad(360 / n) * 0.62), 3), Rotation = deg, BorderSizePixel = 0, BackgroundColor3 = Col.Ghost, ZIndex = p.z or 3, Parent = box }))
	end
	local notches = {}
	local self: any = { Instance = box, shown = 0 }
	local function paint(frac: number)
		local f = math.floor(math.clamp(frac, 0, 1) * n + 0.5)
		for i, s in segs do
			s.BackgroundColor3 = if i <= f then (p.color or Col.Cyan) else Col.Ghost
			s.BackgroundTransparency = if i <= f then 0 else 0.2
		end
	end
	function self:set(frac: number, stage: number, stages: number)
		if #notches ~= stages then
			for _, nd in notches do
				nd:Destroy()
			end
			notches = {}
			for i = 1, stages do
				local deg = (i - 1) * 360 / stages
				table.insert(notches, C.make("Frame", { Name = "Notch" .. (i - 1), AnchorPoint = Vector2.new(0.5, 0.5), Position = polar(r + 3, deg), Size = UDim2.fromOffset(6, 6), Rotation = 45, BorderSizePixel = 0, BackgroundColor3 = Col.Ghost, ZIndex = (p.z or 3) + 1, Parent = box }))
			end
		end
		for i, nd in notches do
			local s = i - 1
			nd.BackgroundColor3 = if s < stage then Col.Cyan elseif s == stage then Col.Starlight else Col.Ghost
			nd.Size = if s == stage then UDim2.fromOffset(8, 8) else UDim2.fromOffset(5, 5)
		end
		local from = self.shown
		self.shown = frac
		if reducedMotion() or math.abs(from - frac) < 0.001 then
			paint(frac)
			return
		end
		-- sweep 0.5 s
		local nv = Instance.new("NumberValue")
		nv.Value = from
		nv.Changed:Connect(paint)
		Motion.tween(nv, 0.5, { Value = frac }, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, "orbit")
		task.delay(0.55, function()
			paint(self.shown)
			nv:Destroy()
		end)
	end
	return self :: OrbitRing
end

----------------------------------------------------------------------------------------------------
-- scanning corner brackets (texture) on the four corners of a frame
function Instruments.brackets(frame: GuiObject, color: Color3?, size: number?, transparency: number?)
	local s = size or 22
	for i, rot in { 0, 90, 180, 270 } do
		local ax = if i == 2 or i == 3 then 1 else 0
		local ay = if i >= 3 then 1 else 0
		C.make("ImageLabel", { Name = "HnBracket" .. i, BackgroundTransparency = 1, Image = Theme.Art.hn.bracket, ImageColor3 = color or Col.Cyan, ImageTransparency = transparency or 0.35, AnchorPoint = Vector2.new(ax, ay), Position = UDim2.fromScale(ax, ay), Size = UDim2.fromOffset(s, s), Rotation = rot, ZIndex = 6, Parent = frame })
	end
end

return Instruments
