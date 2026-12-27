local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local Input = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local LocalPlayer = Players.LocalPlayer

-- WIN 7. Значения применяются заново при запуске. Во время игры они
-- остаются в памяти этого экземпляра, в том числе между раундами.
local defaultKey=Enum.KeyCode.U
local defaultLanguage,defaultTheme="en",1
local Config = {
    UpdateInterval=0.25,
    MonsterName="The Break",
    Players={Enabled=true,Color=Color3.fromHex("00E259")},
    Monster={Enabled=true,Color=Color3.fromHex("DD1C1C")},
    Bots={Enabled=true,Color=Color3.fromHex("9A9A9A")},
    Ghosts={Enabled=true,Color=Color3.fromHex("761DEC")},
    Tasers={Enabled=true,Color=Color3.fromHex("FF8B28")},
    Coins={Enabled=false,Color=Color3.fromHex("FFE225")},
    Markers={Enabled=true},
    ThroughWalls={Enabled=true},
    Opacity=14,
    Grid={Enabled=true,Color=Color3.fromHex("DD0000")},
    Radius=16,
    Fog={Enabled=false},
    Density=30, Height=45, Drift=72,
    Speed=31,
    -- Галочка обозначает включённую коллизию поверхности.
    DoorNoclip={Enabled=true},
    WallNoclip={Enabled=false}
}

local Highlights = {}

-- Список моделей обновляется при появлении и удалении объектов.
local Models = {}
local function Track(object)
    if object:IsA("Model") then
        Models[object] = true
    end
end

local function Normalize(value)
    if type(value) ~= "string" then return "" end
    return (value:lower():gsub("[%s_%-]+", ""))
end

local monsterName = Normalize(Config.MonsterName)
local roleFields = { "EntityType", "Role", "MonsterName", "CharacterName", "Morph" }

local function IsMonsterRole(value)
    local name = Normalize(value)
    return name == monsterName or name == "monster"
end

local function HasMonsterRole(object)
    local kind = object:GetAttribute("Monster")
    if kind == true or (type(kind) == "string" and kind ~= "" and kind ~= "None")
        or object:FindFirstChild("MonsterBody")
        or object:GetAttribute("IsMonster") == true
        or CollectionService:HasTag(object, "Monster")
        or CollectionService:HasTag(object, Config.MonsterName) then
        return true
    end
    for _, key in ipairs(roleFields) do
        if IsMonsterRole(object:GetAttribute(key)) then return true end
        local field = object:FindFirstChild(key)
        if field and field:IsA("StringValue") and IsMonsterRole(field.Value) then
            return true
        end
    end
    return false
end

local function IsMonster(model, humanoid, player)
    if Normalize(model.Name) == monsterName
        or (humanoid and Normalize(humanoid.DisplayName) == monsterName)
        or HasMonsterRole(model) then
        return true
    end
    if player then
        return Normalize(player.DisplayName) == monsterName
            or HasMonsterRole(player)
            or (not player.Neutral and player.Team and IsMonsterRole(player.Team.Name))
    end
    return false
end

local creatureTypes = { bot = true, npc = true, creature = true }
local function IsCreature(model, humanoid)
    return humanoid ~= nil
        or creatureTypes[Normalize(model:GetAttribute("EntityType"))]
        or CollectionService:HasTag(model, "Bot")
        or CollectionService:HasTag(model, "NPC")
        or CollectionService:HasTag(model, "Creature")
end

-- В этом режиме у персонажей часто прозрачный риг. Видимая часть
-- у игроков находится в SuitShell, у Pale — в MonsterBody/PaleCreature/Body.
local function IsBodyCopy(model)
    return model:GetAttribute("Corpse") == true or model:GetAttribute("CorpseOf") ~= nil
        or model.Name:match("^Body_") or model.Name:match("^Mannequin_")
end

local function IsGhost(model,player)
    return model:GetAttribute("Ghost") == true or (player and player:GetAttribute("Ghost") == true)
end
local Storage = game:GetService("ReplicatedStorage")
local function LobbyTest()
    local lobby = workspace:FindFirstChild("Lobby")
    -- Учитываем неполную загрузку карты и отсутствие лобби.
    local map=workspace:FindFirstChild("Map")
    local geometry=map and map:FindFirstChild("Geometry")
    local collision=geometry and geometry:FindFirstChild("Collision")
    local shell=geometry and geometry:FindFirstChild("Shell")
    local gameFloor=(collision and collision:FindFirstChild("Floor")) or (shell and shell:FindFirstChild("Floor"))
    local lower,upper=lobby and lobby:GetAttribute("BoundsMin"),lobby and lobby:GetAttribute("BoundsMax")
    local area=lobby and lobby:FindFirstChild("Collision")
    local floor=area and area:FindFirstChild("Floor")
    return function(model)
        if lobby and model:IsDescendantOf(lobby) then return true end
        local root=model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart or model:FindFirstChild("Head")
        if not root or not root:IsA("BasePart") then return false end
        local p=root.Position
        if not p then return false end
        if gameFloor and gameFloor:IsA("BasePart") then
            local q=gameFloor.CFrame:PointToObjectSpace(p)
            if math.abs(q.Y)>90 or math.abs(q.X)>gameFloor.Size.X/2+24 or math.abs(q.Z)>gameFloor.Size.Z/2+24 then return true end
        end
        if typeof(lower)=="Vector3" and typeof(upper)=="Vector3" then
            return p.X>=lower.X-2 and p.X<=upper.X+2 and p.Z>=lower.Z-2 and p.Z<=upper.Z+2
                and p.Y>=lower.Y-3 and p.Y<=upper.Y+4
        end
        if floor and floor:IsA("BasePart") then
            local q=floor.CFrame:PointToObjectSpace(p)
            return math.abs(q.X)<floor.Size.X/2+3 and math.abs(q.Z)<floor.Size.Z/2+3 and math.abs(q.Y)<48
        end
        return false
    end
end

local function AddPickups(active)
    local map=workspace:FindFirstChild("Map")
    if not map then return end
    local coins=map:FindFirstChild("Coins")
    if coins and Config.Coins.Enabled then
        for _,coin in ipairs(coins:GetChildren()) do
            if coin.Name=="Coin" and ((coin:IsA("BasePart") and coin.Transparency<1) or coin:IsA("Model"))
                and not coin:GetAttribute("Taken") and not coin:GetAttribute("Collected") then
                active[coin]="Coins"
            end
        end
    end
    local pickups=map:FindFirstChild("Pickups")
    if not pickups or not Config.Tasers.Enabled then return end
    local camera=workspace.CurrentCamera
    local fx=camera and camera:FindFirstChild("TaserFx")
    local views={}
    if fx then
        for _,view in ipairs(fx:GetChildren()) do
            if view.Name=="TaserPickupView" and view:IsA("Model") then views[view]=view:GetPivot().Position end
        end
    end
    for _,item in ipairs(pickups:GetChildren()) do
        if item.Name~="Taser" or not item:IsA("Model") or item:GetAttribute("Taken") then continue end
        local target,dist=item,2
        local pos=item:GetPivot().Position
        for view,other in pairs(views) do
            local d=(other-pos).Magnitude
            if d<dist then target,dist=view,d end
        end
        views[target]=nil
        active[target]="Tasers"
    end
end

local function GetCategories()
    local owners,active={},{}
    local inLobby=LobbyTest()
    local function register(model,owner,isPlayer)
        if not model or not model:IsA("Model") or not model:IsDescendantOf(workspace) or owners[model] then return end
        owners[model]=owner or model
        if owner==LocalPlayer or model==LocalPlayer.Character or model.Name==LocalPlayer.Name
            or IsBodyCopy(model) or inLobby(model) then return end
        local ghost=IsGhost(model,owner)
        if not ghost and ((owner and owner:GetAttribute("InRound")==false) or model:GetAttribute("InRound")==false) then return end
        local hum=model:FindFirstChildOfClass("Humanoid")
        local kind=isPlayer and "Players" or "Bots"
        if ghost then
            kind="Ghosts"
        elseif IsMonster(model,hum,isPlayer and owner or nil) or (owner and HasMonsterRole(owner)) then
            kind="Monster"
        end
        active[model]=kind
    end

    for _,player in ipairs(Players:GetPlayers()) do
        local model=player.Character
        if not model or not model:IsDescendantOf(workspace) then
            model=workspace:FindFirstChild(player.Name)
            if model and not model:FindFirstChildOfClass("Humanoid") then model=nil end
        end
        register(model,player,true)
    end
    local roster=Storage:FindFirstChild("Roster")
    if roster then
        for _,bot in ipairs(roster:GetChildren()) do
            local ref=bot:FindFirstChild("Character")
            local model=ref and ref:IsA("ObjectValue") and ref.Value
            register(model or workspace:FindFirstChild(bot.Name),bot,false)
        end
    end
    for model in pairs(Models) do
        if owners[model] or not model:IsDescendantOf(workspace) then continue end
        local humanoid=model:FindFirstChildOfClass("Humanoid")
        local named=Normalize(model.Name)==monsterName
        if not (humanoid or named or model:GetAttribute("Monster") or model:GetAttribute("IsMonster")
            or model:FindFirstChild("MonsterBody") or IsCreature(model,nil)
            or CollectionService:HasTag(model,"Monster") or CollectionService:HasTag(model,Config.MonsterName)
            or IsMonsterRole(model:GetAttribute("Role"))) then continue end
        local root=model.Parent
        while root and root~=workspace and not owners[root] do root=root.Parent end
        if owners[root] then
            if active[root] and active[root]~="Ghosts" and (named or HasMonsterRole(model)) then active[root]="Monster" end
        else
            register(model,nil,false)
        end
    end
    AddPickups(active)
    return active
end

local function TargetFor(model, category)
    if category == "Monster" then
        local body = model:FindFirstChild("MonsterBody")
        local creature = body and body:FindFirstChild("PaleCreature")
        local mesh = creature and creature:FindFirstChild("Body")
        if mesh and mesh:IsA("BasePart") and mesh.Transparency < 1 then return mesh end
        if creature and creature:IsA("Model") then return creature end
        if body and body:IsA("Model") then return body end
    end
    -- SuitShell — Folder. Adornee всего персонажа охватывает и костюм, и снаряжение.
    return model
end

local effects
local UpdateVisuals
-- Штатный Ghost снова скрывает тела при каждом обновлении.
-- Храним только изменённые локальные значения и не меняем Transparency рига.
local ghostParts,ghostFallback={},{}
local function ClearFallback(model)
    local boxes=ghostFallback[model]
    if not boxes then return end
    for _,box in pairs(boxes) do box:Destroy() end
    ghostFallback[model]=nil
end
local function UpdateFallback(model)
    -- Полностью прозрачный риг без SuitShell не рисует обычный Highlight.
    local boxes=ghostFallback[model] or {}
    ghostFallback[model]=boxes
    for part,box in pairs(boxes) do
        if part.Parent~=model or not box.Parent then
            box:Destroy()
            boxes[part]=nil
        end
    end
    for _,part in ipairs(model:GetChildren()) do
        if part:IsA("BasePart") and part.Name~="HumanoidRootPart" and part.Name~="RootPart"
            and (part.Name=="Head" or part.Name:match("Torso$") or part.Name:match("Arm$")
                or part.Name:match("Leg$") or part.Name:match("Hand$") or part.Name:match("Foot$")) then
            local box=boxes[part]
            if not box then
                box=Instance.new("BoxHandleAdornment")
                box.Adornee=part
                box.ZIndex=1
                box.Parent=effects
                boxes[part]=box
            end
            box.AlwaysOnTop=Config.ThroughWalls.Enabled
            box.Color3=Config.Ghosts.Color
            box.Transparency=0.88-0.68*Config.Opacity/100
            box.Size=part.Size
        end
    end
end
local ghostAlpha=0.94
local function ForgetGhost(model)
    ClearFallback(model)
    local parts=ghostParts[model]
    if not parts then return end
    ghostParts[model]=nil
    for part,saved in pairs(parts) do
        if part.Parent and math.abs(part.LocalTransparencyModifier-ghostAlpha)<0.001 then
            part.LocalTransparencyModifier=saved
        end
    end
end
local function WatchGhost(model)
    local parts=ghostParts[model] or {}
    ghostParts[model]=parts
    local visibleMesh=false
    for _,part in ipairs(model:GetDescendants()) do
        if part:IsA("BasePart") and part.Name~="HumanoidRootPart" and part.Transparency<1 then
            visibleMesh=true
            if parts[part]==nil then parts[part]=part.LocalTransparencyModifier end
        end
    end
    if visibleMesh then ClearFallback(model) else UpdateFallback(model) end
end
local function ShowGhosts()
    for model,parts in pairs(ghostParts) do
        for part in pairs(parts) do
            if not part:IsDescendantOf(model) then
                if part.Parent and math.abs(part.LocalTransparencyModifier-ghostAlpha)<0.001 then
                    part.LocalTransparencyModifier=parts[part]
                end
                parts[part]=nil
            elseif part.LocalTransparencyModifier>ghostAlpha+0.001 then
                parts[part]=part.LocalTransparencyModifier
                part.LocalTransparencyModifier=ghostAlpha
            end
        end
    end
end

local function DropLight(entry)
    if entry.saved then
        if entry.light.Parent then
            for key,value in pairs(entry.saved) do entry.light[key] = value end
        end
    else
        entry.light:Destroy()
    end
end
local trackedHeads={}
local function RemoveHighlight(model)
    local entry = Highlights[model]
    if not entry then return end
    Highlights[model] = nil
    trackedHeads[entry] = nil
    ForgetGhost(model)
    DropLight(entry)
    if entry.marker then entry.marker:Destroy() end
end

-- Анимированная голова Pale находится внутри Skinned Mesh, а не на R15-риге.
local function PositionHead(entry)
    local head=entry.headBone
    local marker=entry.marker
    local body=entry.headMesh
    if not (head and marker and marker.Parent and body and body.Parent and head:IsDescendantOf(body)) then
        trackedHeads[entry]=nil
        return
    end
    marker.StudsOffsetWorldSpace=head.TransformedWorldCFrame.Position-body.Position+Vector3.new(0,2.25,0)
end

local function UpdateMarker(entry,model,color)
    local anchor,offset
    trackedHeads[entry],entry.headMesh,entry.headBone=nil,nil,nil
    if Config.Markers.Enabled and entry.category~="Coins" then
        if entry.category=="Tasers" then
            anchor=model:FindFirstChild("Body") or model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart",true)
            offset=1.05
        elseif entry.category=="Monster" then
            local monster=model:FindFirstChild("MonsterBody")
            local creature=monster and monster:FindFirstChild("PaleCreature")
            local mesh=creature and creature:FindFirstChild("Body")
            if mesh and mesh:IsA("BasePart") then
                anchor=mesh
                local head=mesh:FindFirstChild("Head",true)
                if head and head:IsA("Bone") then
                    entry.headBone,entry.headMesh=head,mesh
                    trackedHeads[entry]=true
                end
                offset=mesh.Size.Y/2+0.8
            elseif monster and monster:IsA("Model") then
                local head=monster:FindFirstChild("Head",true)
                if head and head:IsA("BasePart") and head.Transparency<1 then anchor=head end
            end
        end
        if not anchor and entry.category~="Tasers" then
            anchor=model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart")
        end
    end
    if not anchor or not anchor:IsA("BasePart") then
        if entry.marker then entry.marker:Destroy() end
        entry.marker,entry.dot=nil,nil
        return
    end
    local marker=entry.marker
    if not marker or marker.Parent~=effects or not entry.dot.Parent then
        if marker then marker:Destroy() end
        marker=Instance.new("BillboardGui")
        marker.Name="TargetMarker"
        marker.Size=UDim2.fromOffset(16,16)
        marker.LightInfluence=0
        local dot=Instance.new("Frame")
        dot.Position=UDim2.fromOffset(4,4)
        dot.Size=UDim2.fromOffset(8,8)
        dot.Rotation=45
        dot.BorderSizePixel=0
        Instance.new("UIStroke",dot).Color=Color3.fromRGB(25,33,44)
        dot.Parent=marker
        entry.marker,entry.dot=marker,dot
        marker.Parent=effects
    end
    marker.Adornee=anchor
    if entry.headBone then
        PositionHead(entry)
    else
        marker.StudsOffsetWorldSpace=Vector3.new(0,offset or (anchor.Name=="HumanoidRootPart" and 3.2 or 1.65),0)
    end
    marker.AlwaysOnTop=Config.ThroughWalls.Enabled
    marker.Enabled=true
    entry.dot.BackgroundColor3=color
end

local UpdateReadouts
local countLabels = {}
local function UpdateHighlights()
    local active = {}
    if Config.Monster.Enabled or Config.Players.Enabled or Config.Bots.Enabled or Config.Ghosts.Enabled or Config.Grid.Enabled
        or Config.Coins.Enabled or Config.Tasers.Enabled then
        active = GetCategories()
    end
    if not effects or effects.Parent ~= workspace then
        if effects then effects:Destroy() end
        effects = Instance.new("Folder")
        effects.Name = "HighlightManagerEffects"
        effects.Parent = workspace
    end
    local depth = Config.ThroughWalls.Enabled and Enum.HighlightDepthMode.AlwaysOnTop
        or Enum.HighlightDepthMode.Occluded
    for model in pairs(Highlights) do
        if not active[model] or not Config[active[model]].Enabled then RemoveHighlight(model) end
    end
    local counts = {Monster = 0, Players = 0, Bots = 0, Ghosts = 0, Coins = 0, Tasers = 0}
    for model, category in pairs(active) do
        local settings = Config[category]
        if not settings.Enabled then continue end
        local target = TargetFor(model, category)
        local shell = model:FindFirstChild("SuitShell")
        -- Если игра уже показывает GhostSil, используем его без второго контура.
        -- Сохраняем оформление, не меняя управляемое игрой свойство Enabled.
        local native = category=="Ghosts" and model:FindFirstChild("GhostSil") or nil
        if native and not (native:IsA("Highlight") and native.Enabled and native.Adornee==model) then native=nil end
        local entry = Highlights[model]
        if entry and (entry.category~=category or entry.native ~= native or (not native and entry.light.Parent ~= effects)
            or entry.light.Adornee ~= target or entry.shell ~= shell) then
            RemoveHighlight(model)
            entry = nil
        end
        if not entry then
            local light = native or Instance.new("Highlight")
            entry = {light = light, shell = shell, native = native, category=category}
            if native then
                entry.saved = {}
                for _,key in ipairs({"DepthMode","FillColor","OutlineColor","FillTransparency","OutlineTransparency"}) do
                    entry.saved[key] = light[key]
                end
            else
                light.Name = "LocalHighlight"
                light.Adornee = target
            end
            Highlights[model] = entry
        end

        local light = entry.light
        light.DepthMode = depth
        light.FillColor = settings.Color
        light.OutlineColor = settings.Color
        light.FillTransparency = 1-Config.Opacity/100
        -- Приглушённый контур визуально легче на мелких предметах.
        light.OutlineTransparency = category=="Coins" and 0.46 or 0
        if not native then
            light.Enabled = true
            if light.Parent ~= effects then light.Parent = effects end
        end
        if category=="Ghosts" then WatchGhost(model) end
        UpdateMarker(entry,model,settings.Color)
        counts[category] += 1
    end
    ShowGhosts()
    UpdateVisuals(active)
    if UpdateReadouts then UpdateReadouts() end
    for category, label in pairs(countLabels) do
        label.Text = Config[category].Enabled and tostring(counts[category]) or "—"
    end
end

-- Управляем только физическими блокираторами дверей из присланного Workspace.
-- Geometry/Collision/DoorCol и Portal относятся к неподвижным частям проёмов.
local doorOverrides = {}

local function Child(parent, name)
    return parent and parent:FindFirstChild(name)
end

local function RestoreDoorPart(part, entry)
    doorOverrides[part] = nil
    entry.connection:Disconnect()
    local value = entry.original
    if entry.barrierGate then
        -- Пока проход был свободен, ворота могли открыться или закрыться.
        local state = entry.barrierGate:GetAttribute("State")
        if state == "Open" then
            value = false
        elseif state == "Shut" then
            value = true
        end
    end
    if part.CanCollide ~= value then
        part.CanCollide = value
    end
end

local function UpdateDoorCollision()
    local active = {}
    local function Disable(part, barrierGate)
        if not part or not part:IsA("BasePart") then return end
        active[part] = true
        local entry = doorOverrides[part]
        if not entry then
            entry = { original = part.CanCollide }
            doorOverrides[part] = entry
            -- Игра может вернуть коллизию в середине движения створки.
            entry.connection = part:GetPropertyChangedSignal("CanCollide"):Connect(function()
                if doorOverrides[part] == entry and part.CanCollide then
                    part.CanCollide = false
                end
            end)
        end
        entry.barrierGate = barrierGate
        if part.CanCollide then part.CanCollide = false end
    end

    if Config.DoorNoclip.Enabled then
        local gates = Child(Child(workspace, "Map"), "Gates")
        if gates then
            for _, gate in ipairs(gates:GetChildren()) do
                if gate:IsA("Model") and gate.Name:match("^Gate%d+$") then
                    Disable(Child(Child(gate, "Leaf"), "LeafCol"))
                    -- Эти два барьера находятся внутри ворот и закрывают сам проход.
                    local crew = Child(gate, "CrewWall")
                    local monster = Child(gate, "MonsterWall")
                    if crew and crew:IsA("BasePart") and crew.CollisionGroup == "GateCrewWall" then
                        Disable(crew, gate)
                    end
                    if monster and monster:IsA("BasePart") and monster.CollisionGroup == "GateMonster" then
                        Disable(monster, gate)
                    end
                end
            end
        end

        local lobby = Child(workspace, "Lobby")
        local vcDoor = Child(Child(lobby, "Stations"), "VCDoor")
        local openings = Child(Child(lobby, "Shell"), "Openings")
        Disable(Child(vcDoor, "SwingBlock"))
        Disable(Child(openings, "VCDoorBlock"))
    end

    for part, entry in pairs(doorOverrides) do
        if not active[part] then RestoreDoorPart(part, entry) end
    end
end

-- Отдельный список стен, независимо от блокираторов ворот.
local wallNames = {
    WallCol=true, GlassCol=true, HallWallCol=true, HallBack=true,
    HallCornerCol=true, CornerCol=true, HallUpperCol=true
}
local lobbyWalls = {WallN=true, WallS=true, WallE=true, WallW=true, WallCorner=true}
local wallOverrides = {}
local function RestoreWall(part)
    local original = wallOverrides[part]
    if original == nil then return end
    wallOverrides[part] = nil
    if part.CanCollide ~= original then part.CanCollide = original end
end

local function UpdateWalls()
    local current = {}
    local function scan(folder, names)
        if not folder then return end
        for _, part in ipairs(folder:GetChildren()) do
            if not part:IsA("BasePart") then continue end
            local size = part.Size
            -- В Research имя BlockCol есть и у низких предметов.
            local panel = names == wallNames and part.Name == "BlockCol" and size.Y >= 8
                and math.min(size.X,size.Z) <= 4 and math.abs(part.CFrame.UpVector.Y) > 0.95
            if not names[part.Name] and not panel then continue end
            current[part] = true
            if wallOverrides[part] == nil then wallOverrides[part] = part.CanCollide end
            if part.CanCollide then part.CanCollide = false end
        end
    end
    if Config.WallNoclip.Enabled then
        scan(Child(Child(Child(workspace,"Map"),"Geometry"),"Collision"),wallNames)
        scan(Child(Child(workspace,"Lobby"),"Collision"),lobbyWalls)
    end
    for part in pairs(wallOverrides) do
        if not current[part] then RestoreWall(part) end
    end
end

local function Humanoid()
    local char = LocalPlayer.Character
    return char and char:FindFirstChildOfClass("Humanoid")
end

local speedOwner, savedSpeed, lastSpeed, speedSignal
local settingSpeed=false
local function ReleaseSpeed()
    if speedSignal then speedSignal:Disconnect() end
    speedSignal=nil
    if speedOwner and speedOwner.Parent and speedOwner.WalkSpeed==lastSpeed then
        speedOwner.WalkSpeed=savedSpeed
    end
    speedOwner,savedSpeed,lastSpeed=nil,nil,nil
end
local function ApplySpeed()
    if settingSpeed then return end
    local hum=Humanoid()
    if hum~=speedOwner then ReleaseSpeed() end
    if not hum or hum.Health<=0 then return end
    if not speedOwner or hum.WalkSpeed~=lastSpeed then
        speedOwner,savedSpeed=hum,hum.WalkSpeed
    end
    if not speedSignal then
        speedSignal=hum:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
            if not settingSpeed and speedOwner==hum and hum==Humanoid()
                and hum.Health>0 and hum.WalkSpeed~=Config.Speed then
                ApplySpeed()
            end
        end)
    end
    lastSpeed=Config.Speed
    if hum.WalkSpeed~=lastSpeed then
        settingSpeed=true
        hum.WalkSpeed=lastSpeed
        settingSpeed=false
    end
end
local function MaintainSpeed()
    local hum=Humanoid()
    if hum~=speedOwner or (hum and (not speedSignal or hum.WalkSpeed~=Config.Speed)) then ApplySpeed() end
end

-- Решётка закреплена в мировых координатах. По ней движется зона
-- подсветки с опережением в направлении бега. Экранная проекция
-- сохраняет видимость через стены без вмешательства в камеру.
local grids, gridLayer, mist = {}, nil, nil
local function FloorPart()
    local geometry = Child(Child(workspace,"Map"),"Geometry")
    local f = Child(Child(geometry,"Collision"),"Floor") or Child(Child(geometry,"Shell"),"Floor")
    if not f then f = Child(Child(Child(workspace,"Lobby"),"Collision"),"Floor") end
    if f and f:IsA("BasePart") then return f end
    return nil
end
local function Geometry()
    local list = {}
    local function add(obj) if obj then table.insert(list,obj) end end
    add(Child(Child(workspace,"Map"),"Geometry"))
    add(Child(workspace,"Lobby"))
    add(workspace.Terrain)
    return list
end
local function GroundParams()
    local p = RaycastParams.new()
    p.FilterType = Enum.RaycastFilterType.Include
    p.FilterDescendantsInstances = Geometry()
    p.RespectCanCollide = true
    p.IgnoreWater = true
    return p
end
local function Ground(x,y,z,depth,params,floor)
    local hit = workspace:Raycast(Vector3.new(x,y,z),Vector3.new(0,-depth,0),params)
    if hit then
        if hit.Normal.Y < 0.52 then return nil end
        return hit.Position + Vector3.new(0,0.065,0)
    end
    -- В Research пол бывает декоративным MeshPart с CanQuery=false.
    if floor and not floor.CanCollide and not floor.CanQuery then
        local pos=floor.CFrame:PointToObjectSpace(Vector3.new(x,y,z))
        local half=floor.Size*0.5
        if math.abs(pos.X)<=half.X and math.abs(pos.Z)<=half.Z
            and pos.Y>=half.Y and pos.Y-half.Y<=depth then
            return floor.CFrame:PointToWorldSpace(Vector3.new(pos.X,half.Y+0.065,pos.Z))
        end
    end
    return nil
end

local function NewGrid()
    local container=Instance.new("Frame")
    container.Name="TerrainGrid"
    container.BackgroundTransparency=1
    container.Size=UDim2.fromScale(1,1)
    container.Parent=gridLayer
    return {container=container,lines={},nodes={},prior={},params=GroundParams(),
        heightCache={},expires={},fade=0,offset=Vector3.zero,age=0,refresh=0,visibleCount=0}
end

-- Плавный переход яркости вдоль каждой линии. Готовые градиенты
-- используются повторно, включая затухание у края сетки.
local gridFades={}
for i=-12,12 do
    gridFades[i]=NumberSequence.new(math.max(0,i)/12,math.max(0,-i)/12)
end
local function Segment(g,i,a,b,weight,wide,cam)
    local p,q=a.screen,b.screen
    local near=0.14
    if p.Z<=near and q.Z<=near then return false end
    -- За камерой обрезаем только невидимую часть отрезка.
    if p.Z<near then
        p=cam:WorldToScreenPoint(a.world:Lerp(b.world,(near-p.Z)/(q.Z-p.Z)))
    elseif q.Z<near then
        q=cam:WorldToScreenPoint(b.world:Lerp(a.world,(near-q.Z)/(p.Z-q.Z)))
    end
    local view=g.view
    if math.min(p.X,q.X)>view.X or math.max(p.X,q.X)<0
        or math.min(p.Y,q.Y)>view.Y or math.max(p.Y,q.Y)<0 then return false end
    local dx,dy=q.X-p.X,q.Y-p.Y
    local length=math.sqrt(dx*dx+dy*dy)
    if length<0.45 then return false end
    local base=math.max(a.alpha,b.alpha)
    local opacity=math.min(0.97,base*weight)*g.fade*math.min(1,length/3)
    if opacity<0.015 then return false end
    local line=g.lines[i]
    if not line then
        local core=Instance.new("Frame")
        core.Name="GridLine"
        core.BorderSizePixel=0
        core.AnchorPoint=Vector2.new(0.5,0.5)
        local glow=Instance.new("Frame")
        glow.Name="Glow"
        glow.AnchorPoint=Vector2.new(0.5,0.5)
        glow.Position=UDim2.fromScale(0.5,0.5)
        glow.Size=UDim2.new(1,0,1,4)
        glow.BorderSizePixel=0
        glow.Parent=core
        line={core=core,glow=glow,ramp=Instance.new("UIGradient",core),
            halo=Instance.new("UIGradient",glow)}
        core.Parent=g.container
        g.lines[i]=line
    end
    local core=line.core
    local mask=math.clamp(math.round(12*(b.alpha-a.alpha)/base),-12,12)
    if line.mask~=mask then
        line.mask=mask
        line.ramp.Transparency=gridFades[mask]
        line.halo.Transparency=gridFades[mask]
    end
    if line.color~=Config.Grid.Color then
        line.color=Config.Grid.Color
        core.BackgroundColor3=line.color
        line.glow.BackgroundColor3=line.color
    end
    core.Position=UDim2.fromOffset((p.X+q.X)*0.5,(p.Y+q.Y)*0.5)
    core.Size=UDim2.fromOffset(length+0.5,wide and length>11 and 2 or 1)
    core.Rotation=math.deg(math.atan2(dy,dx))
    core.BackgroundTransparency=1-opacity
    line.glow.BackgroundTransparency=1-opacity*0.15
    core.Visible=true
    return true
end

local function Project(model,g,dt)
    local camera=workspace.CurrentCamera
    local root=model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart
    if not camera or not root or not root:IsA("BasePart") then
        g.container.Visible=false
        return
    end
    local pos,r=root.Position,Config.Radius
    local step=r/5
    g.age+=dt
    g.refresh-=dt
    if g.refresh<=0 then
        g.params.FilterDescendantsInstances=Geometry()
        g.refresh=0.48
    end
    local floor=FloorPart()
    local center=Ground(pos.X,pos.Y+0.2,pos.Z,85,g.params,floor)
    if not center then
        g.container.Visible=false
        return
    end
    local delta=g.last and pos-g.last or Vector3.zero
    local reset=delta.Magnitude>math.max(12,r) or g.radius~=r or g.floor~=floor
    if reset or not g.level or math.abs(center.Y-g.level)>2.25 then
        g.heightCache,g.expires={},{}
        g.level,g.radius,g.floor=center.Y,r,floor
        if reset then g.offset=Vector3.zero end
    end
    g.last=pos
    local velocity=root.AssemblyLinearVelocity
    local flat=Vector3.new(velocity.X,0,velocity.Z)
    if not reset and dt>0 and flat.Magnitude<0.4 then
        flat=Vector3.new(delta.X,0,delta.Z)/dt
    end
    local speed=flat.Magnitude
    local lead=speed>0.45 and flat.Unit*math.min(speed*0.19,r*0.41) or Vector3.zero
    g.offset=g.offset:Lerp(lead,1-math.exp(-dt*8))
    local focus=center+g.offset
    local distance=camera:WorldToScreenPoint(focus).Z
    if distance < -r*1.6 then
        g.container.Visible=false
        return
    end
    g.container.Visible=true
    g.view=camera.ViewportSize
    local ix,iz=math.round(focus.X/step),math.round(focus.Z/step)
    local travel=math.min(1,g.offset.Magnitude/(0.25*r))
    local forward=travel>0.02 and g.offset.Unit or Vector3.zero

    -- Высоты привязаны к узлам карты. Срок обновления распределён
    -- между кадрами, при движении замеряем только новые узлы.
    local function sample(i,j)
        local row,times=g.heightCache[i],g.expires[i]
        if not row then
            row,times={},{}
            g.heightCache[i],g.expires[i]=row,times
        end
        if not times[j] or times[j]<=g.age then
            local x,z=i*step,j*step
            local span=math.sqrt((x-center.X)^2+(z-center.Z)^2)
            local rise=math.clamp(2.1+0.68*span,2.1,10)
            local hit=Ground(x,center.Y+rise,z,2*rise+0.8,g.params,floor)
            row[j]=hit or false
            times[j]=g.age+(hit and 0.44 or 0.17)+((i*31+j*17)%29)*0.012
        end
        return row[j]
    end
    if not g.clean or g.age>=g.clean then
        g.clean=g.age+0.8
        for i,row in pairs(g.heightCache) do
            if math.abs(i-ix)>8 then
                g.heightCache[i],g.expires[i]=nil,nil
            else
                for j in pairs(row) do
                    if math.abs(j-iz)>8 then
                        row[j],g.expires[i][j]=nil,nil
                    end
                end
            end
        end
    end
    local used,count=0,0
    local function node(i,j)
        local dx,dz=i*step-focus.X,j*step-focus.Z
        local along=(dx*forward.X+dz*forward.Z)/r
        local dist=math.sqrt(math.max(0,(dx*dx+dz*dz)/(r*r)-0.16*travel*along*along))
        if dist>1.2 then return nil end
        local point=sample(i,j)
        if not point then return nil end
        local k=math.clamp((1-dist)/0.5,0,1)
        local radial=math.cos(10*dist-3.8*g.age)
        local sweep=math.cos(7*along-4.8*g.age)
        local pulse=0.70+0.17*(radial+(sweep-radial)*travel)
        count+=1
        local a=g.nodes[count]
        if not a then
            a={}
            g.nodes[count]=a
        end
        a.i,a.j,a.world=i,j,point
        a.alpha=k*k*(3-2*k)*pulse
        a.screen=camera:WorldToScreenPoint(point)
        return a
    end
    local function draw(a,b,wide)
        if Segment(g,used+1,a,b,wide and 1.16 or 0.91,wide,camera) then used+=1 end
    end
    local function join(a,b,wide)
        if not a or not b or math.max(a.alpha,b.alpha)<0.012 then return end
        -- На ступенях проверяем середину. Сетку не натягиваем через обрывы.
        local dy=math.abs(a.world.Y-b.world.Y)
        if dy>math.max(1.7,1.15*step) then return end
        if dy>0.14 or step>3.2 then
            local mid=node((a.i+b.i)*0.5,(a.j+b.j)*0.5)
            if not mid then return end
            local limit=math.max(0.94,step*0.63)
            if math.abs(a.world.Y-mid.world.Y)>limit or math.abs(mid.world.Y-b.world.Y)>limit then return end
            if math.abs(mid.world.Y-(a.world.Y+b.world.Y)*0.5)>0.055 then
                draw(a,mid,wide)
                draw(mid,b,wide)
                return
            end
        end
        draw(a,b,wide)
    end
    local prior=g.prior
    table.clear(prior)
    for i=ix-6,ix+6 do
        local prev=nil
        for j=iz-6,iz+6 do
            local cur=node(i,j)
            join(prev,cur,i%3==0)
            join(prior[j],cur,j%3==0)
            prior[j],prev=cur,cur
        end
    end
    for i=used+1,g.visibleCount do g.lines[i].core.Visible=false end
    g.visibleCount=used
end

local function ClearMist()
    if mist then mist.folder:Destroy() end
    mist=nil
end
local function TuneCloud(cloud)
    local emitter=cloud.emitter
    local h=Config.Height/10
    local width=cloud.width
    local opacity=Config.Density/100
    cloud.part.Size=Vector3.new(width*0.8,h*0.4,width*0.8)
    cloud.part.Position=cloud.ground+Vector3.new(0,h*cloud.layer,0)
    emitter.Rate=0.42+opacity*1.25
    emitter.TimeScale=math.min(1,Config.Drift/100)
    local speed=math.max(1,Config.Drift/100)
    emitter.Speed=NumberRange.new(0.12*speed,0.46*speed)
    local k=NumberSequenceKeypoint.new
    emitter.Transparency=NumberSequence.new({
        k(0,1),k(0.24,1-opacity*0.44),k(0.54,1-opacity*0.54),k(0.86,1-opacity*0.24),k(1,1)
    })
    local size=math.sqrt(width*h)*0.98
    emitter.Size=NumberSequence.new({k(0,size*0.72),k(0.45,size),k(1,size*1.3)})
    emitter.Squash=NumberSequence.new(math.clamp(-math.sqrt(width/h)*0.52,-1.8,0))
end
local function AddCloud(m,point,width)
    local p=Instance.new("Part")
    p.Name="MistSource"
    p.Anchored,p.CanCollide,p.CanTouch,p.CanQuery=true,false,false,false
    p.Transparency,p.CastShadow=1,false
    p.CFrame=CFrame.new(point)*CFrame.Angles(0,m.rng:NextNumber(-0.55,0.55),0)
    local e=Instance.new("ParticleEmitter")
    e.Texture="rbxasset://textures/particles/smoke_main.dds"
    e.Color=ColorSequence.new(Color3.fromRGB(174,195,211),Color3.fromRGB(222,232,241))
    e.LightInfluence,e.LightEmission=0.58,0.035
    e.Orientation=Enum.ParticleOrientation.FacingCameraWorldUp
    e.EmissionDirection=Enum.NormalId.Right
    e.SpreadAngle=Vector2.new(8,40)
    e.Lifetime=NumberRange.new(5,9)
    e.Rotation=NumberRange.new(-8,8)
    e.RotSpeed=NumberRange.new(-2,2)
    e.Drag=0.17
    local cloud={part=p,emitter=e,ground=point,width=width,layer=m.rng:NextNumber(0.25,0.64)}
    TuneCloud(cloud)
    e.Parent=p
    p.Parent=m.folder
    e:Emit(3)
    if Config.Drift==0 then
        e.TimeScale=1
        e:FastForward(110)
        e.TimeScale=0
    end
    table.insert(m.clouds,cloud)
end
local function MakeMist(floor)
    local folder=Instance.new("Folder")
    folder.Name="LowMist"
    folder.Parent=effects
    local overlap=OverlapParams.new()
    overlap.FilterType=Enum.RaycastFilterType.Include
    local list=Geometry()
    local gates=Child(Child(workspace,"Map"),"Gates")
    if gates then table.insert(list,gates) end
    overlap.FilterDescendantsInstances=list
    local m={floor=floor,folder=folder,cf=floor.CFrame,size=floor.Size,clouds={},rng=Random.new(71),
        overlap=overlap,params=GroundParams(),index=0,nx=math.clamp(math.ceil(floor.Size.X/13),1,22),
        nz=math.clamp(math.ceil(floor.Size.Z/13),1,22)}
    return m
end
local function Drift()
    local m=mist
    if not m then return end
    if m.height~=Config.Height or m.density~=Config.Density or m.drift~=Config.Drift then
        for _,cloud in ipairs(m.clouds) do TuneCloud(cloud) end
        m.height,m.density,m.drift=Config.Height,Config.Density,Config.Drift
    end
    -- Заполняем карту постепенно. Сужаем облака в коридорах и пропускаем стены.
    for _=1,6 do
        if m.index>=m.nx*m.nz then return end
        local i,j=m.index%m.nx,math.floor(m.index/m.nx)
        m.index+=1
        for _try=1,3 do
            local x=((i+m.rng:NextNumber(0.22,0.78))/m.nx-0.5)*m.size.X
            local z=((j+m.rng:NextNumber(0.22,0.78))/m.nz-0.5)*m.size.Z
            local origin=m.cf:PointToWorldSpace(Vector3.new(x,m.size.Y/2+4,z))
            local ground=Ground(origin.X,origin.Y,origin.Z,6,m.params,m.floor)
            if not ground or ground.Y>origin.Y-2.4 then continue end
            local width=11
            local probe=ground+Vector3.new(0,1.7,0)
            for _,part in ipairs(workspace:GetPartBoundsInBox(CFrame.new(probe),Vector3.new(14,2.8,14),m.overlap)) do
                if part==m.floor or not part:IsA("BasePart") or part.Size.Y<1 then continue end
                local q=part.CFrame:PointToObjectSpace(probe)
                local half=part.Size*0.5
                local dx,dz=math.max(0,math.abs(q.X)-half.X),math.max(0,math.abs(q.Z)-half.Z)
                width=math.min(width,1.52*math.sqrt(dx*dx+dz*dz)-0.4)
            end
            if width>=3.3 then
                AddCloud(m,ground,width)
                break
            end
        end
    end
end

-- Миниатюрная сетка под лежащими электрошокерами. Обновляется вместе с
-- подсветкой предметов, без покадрового обхода и изменений моделей игры.
local UpdatePickupGrids, ClearPickupGrids
do
    local pads={}
    local function makePad(frame)
        local part=Instance.new("Part")
        part.Name="TaserFloorGrid"
        part.Size=Vector3.new(3.2,0.05,3.2)
        part.Anchored,part.CanCollide,part.CanTouch,part.CanQuery=true,false,false,false
        part.Transparency,part.CastShadow=1,false
        part.CFrame=frame
        local gui=Instance.new("SurfaceGui")
        gui.Name="PickupGrid"
        gui.Face=Enum.NormalId.Top
        gui.SizingMode=Enum.SurfaceGuiSizingMode.FixedSize
        gui.CanvasSize=Vector2.new(192,192)
        gui.Active,gui.LightInfluence=false,0
        gui.AlwaysOnTop=Config.ThroughWalls.Enabled
        gui.Parent=part
        local lines={}
        for j=-2,2 do
            local offset=96+30*j
            local strength=1-(j/3)^2
            local k=NumberSequenceKeypoint.new
            local fade=NumberSequence.new({
                k(0,1),k(0.18,1-0.47*strength),k(0.5,1-0.92*strength),
                k(0.82,1-0.47*strength),k(1,1)
            })
            local width=j==0 and 5 or 3
            for direction=1,2 do
                local line=Instance.new("Frame")
                line.BorderSizePixel=0
                line.BackgroundColor3=Config.Tasers.Color
                line.AnchorPoint=Vector2.new(0.5,0.5)
                local horizontal=direction==1
                line.Position=horizontal and UDim2.fromOffset(96,offset) or UDim2.fromOffset(offset,96)
                line.Size=horizontal and UDim2.fromOffset(192,width) or UDim2.fromOffset(width,192)
                local gradient=Instance.new("UIGradient")
                gradient.Transparency=fade
                gradient.Rotation=horizontal and 0 or 90
                gradient.Parent=line
                line.Parent=gui
                table.insert(lines,line)
            end
        end
        part.Parent=effects
        return {part=part,gui=gui,lines=lines,color=Config.Tasers.Color}
    end

    local function padFrame(pos,params,floor)
        local hit=workspace:Raycast(pos+Vector3.new(0,0.6,0),Vector3.new(0,-6,0),params)
        if hit then
            local normal=hit.Normal
            if normal.Y<0.55 then return nil end
            local right=Vector3.new(normal.Y,-normal.X,0).Unit
            return CFrame.fromMatrix(hit.Position+normal*0.085,right,normal)
        end
        -- В Research пол может быть невидим для лучей.
        if floor and not floor.CanQuery and not floor.CanCollide then
            local q=floor.CFrame:PointToObjectSpace(pos)
            local half=floor.Size*0.5
            if math.abs(q.X)<=half.X and math.abs(q.Z)<=half.Z and q.Y>=half.Y-0.6 and q.Y<=half.Y+5.4 then
                return floor.CFrame*CFrame.new(q.X,half.Y+0.085,q.Z)
            end
        end
        return nil
    end

    local function remove(item,pad)
        pads[item]=nil
        pad.part:Destroy()
    end
    ClearPickupGrids=function()
        for item,pad in pairs(pads) do remove(item,pad) end
    end
    UpdatePickupGrids=function(active)
        if not Config.Tasers.Enabled or not effects then
            ClearPickupGrids()
            return
        end
        for item,pad in pairs(pads) do
            if active[item]~="Tasers" or pad.part.Parent~=effects or pad.gui.Parent~=pad.part then
                remove(item,pad)
            end
        end
        local params,floor
        for item,category in pairs(active) do
            if category~="Tasers" then continue end
            if not params then params,floor=GroundParams(),FloorPart() end
            local frame=padFrame(item:GetPivot().Position,params,floor)
            local pad=pads[item]
            if not frame then
                if pad then remove(item,pad) end
            elseif not pad then
                pads[item]=makePad(frame)
            else
                if pad.part.CFrame~=frame then pad.part.CFrame=frame end
                pad.gui.AlwaysOnTop=Config.ThroughWalls.Enabled
                if pad.color~=Config.Tasers.Color then
                    pad.color=Config.Tasers.Color
                    for _,line in ipairs(pad.lines) do line.BackgroundColor3=pad.color end
                end
            end
        end
    end
end

local function VisualStep(dt)
    for entry in pairs(trackedHeads) do PositionHead(entry) end
    for model,g in pairs(grids) do
        g.fade=math.clamp(g.fade+dt*(g.active and 4 or -6),0,1)
        if g.fade==0 and not g.active then
            g.container:Destroy()
            grids[model]=nil
        else
            Project(model,g,dt)
        end
    end
    Drift()
end
UpdateVisuals=function(active)
    for model,g in pairs(grids) do
        if g.container.Parent~=gridLayer then
            g.container:Destroy()
            grids[model]=nil
        else
            g.active=false
        end
    end
    if Config.Grid.Enabled then
        local function add(model)
            local g=grids[model] or NewGrid()
            grids[model]=g
            g.active=true
        end
        for model,category in pairs(active) do
            if category=="Monster" then add(model) end
        end
        local character=LocalPlayer.Character
        if character and character:IsDescendantOf(workspace) and not IsGhost(character,LocalPlayer) and not LobbyTest()(character)
            and IsMonster(character,Humanoid(),LocalPlayer) then add(character) end
    end
    local floor=Config.Fog.Enabled and FloorPart()
    if mist and (not floor or mist.floor~=floor or mist.folder.Parent~=effects
        or mist.size~=floor.Size or mist.cf~=floor.CFrame
        or (#mist.clouds>0 and mist.clouds[1].part.Parent~=mist.folder)) then
        ClearMist()
    end
    if floor and not mist then mist=MakeMist(floor) end
    UpdatePickupGrids(active)
end

local Gui = Instance.new("ScreenGui")
Gui.Name = "HighlightMenu"
Gui.ResetOnSpawn = false
Gui.DisplayOrder = 120
Gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gridLayer=Instance.new("Frame")
gridLayer.Name="FloorProjection"
gridLayer.Size=UDim2.fromScale(1,1)
gridLayer.BackgroundTransparency=1
gridLayer.Parent=Gui

-- Нативные элементы Roblox в стиле Windows 7 Aero по образцу 7.css.
local rgb = Color3.fromRGB
local white, ink, paper = rgb(255,255,255), rgb(24,30,36), rgb(240,240,240)
local translations={ ["Русский"]="Russian",
    ["Подсветка"]="Highlights",["Игрок"]="Player",
    ["Оформление"]="Appearance",["Персонажи"]="Characters",["Параметры"]="Options",
    ["Целей"]="Targets",["Цвет"]="Color",["Игроки"]="Players",["Монстр"]="Monster",
    ["Боты"]="Bots",["Призраки"]="Ghosts",
    ["Подсветка сквозь стены"]="See highlights through walls",["Метки"]="Markers",
    ["Двери"]="Doors",["Стены"]="Walls",
    ["Сетка под монстром"]="Monster grid",["Показывать сетку"]="Show grid",
    ["Радиус сетки"]="Grid radius",["Туман у пола"]="Ground fog",["Показывать туман"]="Show fog",
    ["Настроить"]="Customize",["Свернуть"]="Collapse",["Плотность"]="Density",["Высота"]="Height",
    ["Скорость тумана"]="Drift speed",

    ["Скорость игрока"]="Player speed",["Скорость"]="Speed",
    ["Тема окна"]="Window theme",["Голубая"]="Sky blue",
    ["Изумрудная"]="Emerald",["Лавандовая"]="Lavender",["Чёрная"]="Black",["Язык интерфейса"]="Language",
    ["Курсор в игре"]="Game cursor",["Сбросить"]="Reset",["В игру"]="Back",["Меню"]="Menu",
    ["Выбор цвета"]="Choose a color",["Готово"]="OK",["Отмена"]="Cancel",
    ["Образцы"]="Presets",["Новый"]="New",["Текущий"]="Current",
    ["Закрыть"]="Close",["Изменить цвет"]="Change color",["Настройки тумана"]="Fog settings",
    ["Переместить окно"]="Move window",["Визуал"]="Visual",["Разделы"]="Sections",
    ["Курсор"]="Cursor",["Скрыть"]="Hide",["Визуальные эффекты"]="Visual effects",
    ["Перемещение"]="Movement",["Текущая скорость"]="Current speed",
    ["Поставьте галочку, чтобы проходить насквозь."]="Check a box to pass through that surface.",
    ["Категория"]="Category",["Электрошокеры"]="Tasers",["Монеты"]="Coins",
    ["Отображение"]="Display",["Заливка"]="Fill opacity",["Сквозь стены"]="Through walls",
    ["Клавиша меню"]="Menu shortcut",["Открыть или скрыть окно"]="Show or hide the window",
    ["Нажмите клавишу"]="Press a key",["Предметы"]="Items"
}
local language=defaultLanguage
local labels={}
local function T(text)
    return language=="en" and translations[text] or text
end
local function Write(label,text)
    if text~="" and text~="—" then labels[label]=text else labels[label]=nil end
    label.Text=T(text)
end
local themes={
    {"Голубая","D0ECFF","9AC6EA","5B97CF","91CAF3","F0F0F0","FFFFFF","181E24","003366","425568","B8BFC6","D8F0FF","FFFFFF","05182B"},
    {"Изумрудная","C1F7E7","73D5B7","187F6D","46B198","E2F2ED","F9FFFC","132F28","005643","3A665B","97BFAF","C3F1DF","D9F6EA","082A22"},
    {"Лавандовая","F1E8FF","CDB6EF","8A70BD","BDA8E3","F0ECF8","FCFAFF","282139","543187","655678","C5B8D8","E9DEFC","F0E7FF","241938"},
    {"Чёрная","373A40","22252A","101114","1D2024","191B1E","101113","D3D6DE","AFC5E8","A2A8B3","41454D","283757","303339","E0E3E9"}
}
for _,t in ipairs(themes) do
    for i=2,#t do t[i]=Color3.fromHex(t[i]) end
end
-- Ночная палитра. У стекла и градиентных кнопок белая основа для умножения цветов UIGradient.
local night=themes[4]
night.edge=rgb(91,98,110)
night.focus=rgb(116,143,190)
night.shadow=rgb(6,7,9)
night.silver=rgb(175,183,197)
local theme=defaultTheme
local stylers={}
local function Style(fn)
    table.insert(stylers,fn)
    fn(themes[theme])
end
local function Paint()
    for _,fn in ipairs(stylers) do fn(themes[theme]) end
    for label,text in pairs(labels) do label.Text=T(text) end
end
local function GlassColor(gradient,t)
    local k=ColorSequenceKeypoint.new
    gradient.Color=ColorSequence.new({k(0,t[2]),k(0.46,t[3]),k(0.49,t[4]),k(1,t[5])})
end
local function SwatchText(label,color)
    label.Text="#"..color:ToHex():upper()
    label.TextColor3=(color.R*0.299+color.G*0.587+color.B*0.114)>0.54 and rgb(18,24,30) or white
end

local function Box(parent, class, x, y, w, h, color, radius, border)
    local o = Instance.new(class)
    o.Position = UDim2.fromOffset(x, y)
    o.Size = UDim2.fromOffset(w, h)
    o.BackgroundColor3 = color or white
    o.BackgroundTransparency = color and 0 or 1
    o.BorderSizePixel = 0
    if radius then Instance.new("UICorner", o).CornerRadius = UDim.new(0, radius) end
    if border then
        local edge = Instance.new("UIStroke")
        edge.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
        edge.Color = border
        edge.Parent = o
    end
    if class == "TextButton" then
        o.Text = ""
        o.AutoButtonColor = false
    end
    o.Parent = parent
    return o
end

local function Label(parent, text, x, y, w, h, color, size, center)
    local t = Box(parent, "TextLabel", x, y, w, h)
    Write(t,text)
    local tone=8
    if color==rgb(0,51,102) or color==rgb(0,81,155) then tone=9
    elseif color==rgb(66,85,104) then tone=10 end
    Style(function(p) t.TextColor3=p[tone] end)
    t.TextSize, t.Font = size or 15, Enum.Font.SourceSans
    t.TextXAlignment = center and Enum.TextXAlignment.Center or Enum.TextXAlignment.Left
    return t
end

local function Finish(top,upper,lower,bottom)
    local k=ColorSequenceKeypoint.new
    return ColorSequence.new({k(0,top),k(0.47,upper),k(0.49,lower),k(1,bottom)})
end
local function Gloss(parent, top, upper, lower, bottom, angle)
    local g = Instance.new("UIGradient")
    g.Color = Finish(top,upper,lower,bottom)
    g.Rotation = angle or 90
    g.Parent = parent
    return g
end
night.button=Finish(rgb(58,61,67),rgb(44,46,50),rgb(32,34,38),rgb(23,25,28))
night.hover=Finish(rgb(65,73,87),rgb(52,60,73),rgb(39,46,58),rgb(29,36,48))
night.selected=Finish(rgb(65,84,125),rgb(49,66,103),rgb(40,56,91),rgb(29,42,71))
night.primaryHover=Finish(rgb(75,99,146),rgb(60,80,124),rgb(47,67,107),rgb(36,52,86))
night.pressed=Finish(rgb(17,26,45),rgb(27,39,63),rgb(31,45,71),rgb(42,57,85))
night.close=Finish(rgb(135,69,64),rgb(112,49,46),rgb(90,32,31),rgb(110,40,35))

local function Line(parent, x, y, w, h, color, angle)
    local line = Box(parent, "Frame", x,y,w,h,color)
    line.Rotation = angle or 0
    return line
end

local W, H = 638, 487
local window = Box(Gui, "Frame", 30, 100, W, H)
window.ZIndex=3
window.Name = "WIN 7"
local scale = Instance.new("UIScale", window)
for i = 4, 1, -1 do
    Box(window,"Frame",2-i*2,4-i*2,W+i*4,H+i*4,rgb(0,12,25),7+i*2).BackgroundTransparency = 0.90
end
local glass = Box(window,"Frame",0,0,W,H,white,7,rgb(23,50,73))
Gloss(glass,rgb(208,236,255),rgb(154,198,234),rgb(91,151,207),rgb(145,202,243),65)
local rim=Box(glass,"Frame",1,1,W-2,H-2,nil,6,white).UIStroke
rim.Transparency=0.34
local bar = Box(glass,"TextButton",3,2,W-62,30)
bar.Name, bar.Selectable = "Переместить окно", false
local icon = Box(bar,"Frame",8,7,16,13,white,2,rgb(35,65,103))
Gloss(icon,rgb(155,236,254),rgb(80,171,226),rgb(22,105,196),rgb(54,150,233))
Line(icon,6,13,4,3,rgb(48,68,94))
Line(icon,3,16,10,1,rgb(48,68,94))
Line(icon,4,5,4,2,white,45)
Line(icon,6,4,7,2,white,-47)
local title = Label(bar,"WIN 7",33,0,249,28,rgb(5,24,43),17)
title.Font=Enum.Font.SourceSansSemibold
title.TextStrokeTransparency=0.64
local body = Box(glass,"Frame",7,33,W-14,H-40,paper,nil,rgb(61,87,108))
body.Active = true
do
    local line=Line(body,0,0,W-14,1,white)
    Style(function(t)
        local dark=t==night
        glass.BackgroundTransparency=dark and 0 or 0.13
        glass.UIStroke.Color=dark and night.shadow or rgb(23,50,73)
        rim.Color=dark and night.edge or white
        icon.BackgroundColor3=dark and night.silver or white
        title.TextStrokeColor3=dark and night.shadow or white
        body.UIStroke.Color=dark and night.shadow or rgb(61,87,108)
        line.BackgroundColor3=dark and t[11] or white
    end)
end

local function Button(parent, text, x,y,w,h, onClick, style)
    local close = style == "close"
    local button = Box(parent,"TextButton",x,y,w,h,white,3,rgb(141,143,143))
    button.Name = text
    local face = Box(button,"Frame",1,1,w-2,h-2,white,2)
    local gradient = Gloss(face,white,white,white,white)
    local focused, hover, down = false, false, false
    local function render()
        local hot = hover or focused or style == "default"
        local t=themes[theme]
        if t==night then
            face.BackgroundColor3=white
            button.BackgroundColor3=down and night.shadow or (hot and rgb(69,84,110) or t[11])
            button.UIStroke.Color=(hot or down) and night.focus or night.edge
            if close then
                gradient.Color=(hot or down) and night.close or night.button
                button.UIStroke.Color=hot and not down and rgb(146,78,71) or night.shadow
                button.BackgroundColor3=down and night.shadow or (hot and rgb(120,60,55) or t[11])
            elseif down then
                gradient.Color=night.pressed
            elseif style=="default" then
                gradient.Color=(hover or focused) and night.primaryHover or night.selected
            else
                gradient.Color=hot and night.hover or night.button
            end
            return
        end
        face.BackgroundColor3=close and white or t[13]
        local a,b,c,d,edge
        if close then
            a,b,c,d,edge = 0xF6B5A4,0xDF7867,0xB23722,0xDC735A,0x723222
            if hot then a,b,c,d = 0xFFCB99,0xFF7950,0xDD260C,0xFF7040 end
            if down then a,b,c,d = 0x923217,0xC04818,0x922407,0xBD4F29 end
        elseif down then
            a,b,c,d,edge = 0xD5EAF6,0xC4E5F6,0x98D1EF,0x68B3DB,0x426882
        elseif hot then
            a,b,c,d,edge = 0xF4FCFF,0xEAF6FD,0xBEE6FD,0xA7D9F5,0x3C7FB1
        else
            a,b,c,d,edge = 0xFCFCFC,0xF2F2F2,0xEBEBEB,0xCFCFCF,0x8E8F8F
        end
        local function col(v) return rgb(math.floor(v/65536),math.floor(v/256)%256,v%256) end
        local k = ColorSequenceKeypoint.new
        gradient.Color = ColorSequence.new({k(0,col(a)),k(0.46,col(b)),k(0.48,col(c)),k(1,col(d))})
        if not close and (hot or down) then
            gradient.Color=ColorSequence.new({k(0,down and t[3] or t[7]),k(0.46,t[12]),k(0.49,t[2]),k(1,t[3])})
            button.UIStroke.Color=t[4]
        else
            button.UIStroke.Color=col(edge)
        end
        button.BackgroundColor3 = close and rgb(254,178,148) or white
    end
    if close then
        local a=Line(button,w/2-7,h/2-1,14,2,white,45)
        local b=Line(button,w/2-7,h/2-1,14,2,white,-45)
        Style(function(t)
            local c=t==night and t[8] or white
            a.BackgroundColor3,b.BackgroundColor3=c,c
        end)
    else
        Label(button,text,0,0,w,h,ink,15,true)
    end
    button.MouseEnter:Connect(function()
        hover = true
        render()
    end)
    button.MouseLeave:Connect(function()
        hover, down = false, false
        render()
    end)
    button.MouseButton1Down:Connect(function()
        down = true
        render()
    end)
    button.MouseButton1Up:Connect(function()
        down = false
        render()
    end)
    button.SelectionGained:Connect(function()
        focused = true
        render()
    end)
    button.SelectionLost:Connect(function()
        focused, down = false, false
        render()
    end)
    Style(render)
    button.Activated:Connect(onClick)
    return button
end

-- Палитра HSV. Применение по кнопке сохраняет цвет, отмена не меняет его.
local OpenPicker,HidePicker,PickMove,PickEnd
do
    local shade=Box(window,"TextButton",0,0,W,H,rgb(0,12,32),7)
    shade.BackgroundTransparency,shade.Visible,shade.ZIndex=0.54,false,12
    shade.Selectable=false
    local dialog=Box(shade,"Frame",140,60,358,366,white,6,rgb(32,63,86))
    dialog.Active=true
    local top=Gloss(dialog,white,white,white,white,65)
    local caption=Label(dialog,"Выбор цвета",12,1,302,29,ink,17)
    local pad=Box(dialog,"Frame",6,31,346,329,white,nil,rgb(84,104,128))
    Style(function(t)
        GlassColor(top,t)
        shade.BackgroundColor3=t==night and night.shadow or rgb(0,12,32)
        dialog.UIStroke.Color=t==night and night.edge or rgb(32,63,86)
        pad.UIStroke.Color=t==night and night.shadow or rgb(84,104,128)
        caption.TextColor3=t[14]
        pad.BackgroundColor3=t[7]
    end)
    local square=Box(pad,"TextButton",15,15,222,149,white,nil,rgb(108,125,141))
    local tint=Box(square,"Frame",0,0,222,149,white)
    local value=Box(square,"Frame",0,0,222,149,rgb(0,0,0))
    local left=Instance.new("UIGradient",tint)
    left.Transparency=NumberSequence.new(0,1)
    local bottom=Instance.new("UIGradient",value)
    bottom.Transparency=NumberSequence.new(1,0)
    bottom.Rotation=90
    local dot=Box(square,"Frame",0,0,10,10,nil,5,white)
    Box(dot,"Frame",1,1,8,8,nil,5,rgb(24,24,24))
    local hue=Box(pad,"TextButton",251,15,19,149,white,nil,rgb(108,125,141))
    local spectrum=Instance.new("UIGradient",hue)
    local stops={}
    for i=0,6 do stops[i+1]=ColorSequenceKeypoint.new(i/6,Color3.fromHSV(i/6,1,1)) end
    spectrum.Color,spectrum.Rotation=ColorSequence.new(stops),90
    local notch=Box(hue,"Frame",-3,0,25,3,white,1,rgb(35,45,55))
    Label(pad,"Текущий",274,13,70,20,ink,13,true)
    local before=Box(pad,"Frame",285,37,47,34,white,2,rgb(125,141,159))
    Label(pad,"Новый",274,81,70,20,ink,13,true)
    local after=Box(pad,"Frame",285,105,47,34,white,2,rgb(125,141,159))
    Label(pad,"Образцы",15,174,222,22,ink,15)
    local sample=Label(pad,"",14,285,116,27,ink,15,true)
    sample.BackgroundTransparency=0
    local h,s,v,setting,refresh,dragging,pointer
    local function paintColor()
        local color=Color3.fromHSV(h,s,v)
        square.BackgroundColor3=Color3.fromHSV(h,1,1)
        dot.Position=UDim2.fromOffset(math.round(222*s)-5,math.round(149*(1-v))-5)
        notch.Position=UDim2.fromOffset(-3,math.round(149*h)-2)
        after.BackgroundColor3=color
        sample.BackgroundColor3=color
        SwatchText(sample,color)
    end
    PickMove=function(input)
        if not dragging or not (input==pointer or
            (pointer.UserInputType==Enum.UserInputType.MouseButton1 and input.UserInputType==Enum.UserInputType.MouseMovement)) then return end
        local x=math.clamp((input.Position.X-dragging.AbsolutePosition.X)/math.max(1,dragging.AbsoluteSize.X),0,1)
        local y=math.clamp((input.Position.Y-dragging.AbsolutePosition.Y)/math.max(1,dragging.AbsoluteSize.Y),0,1)
        if dragging==hue then h=y else s,v=x,1-y end
        paintColor()
    end
    PickEnd=function(input)
        if not input or input==pointer or input.UserInputType==Enum.UserInputType.MouseButton1 then
            dragging,pointer=nil,nil
        end
    end
    for _,control in ipairs({hue,square}) do
        control.InputBegan:Connect(function(input)
            if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
                dragging,pointer=control,input
                PickMove(input)
            end
        end)
    end
    local colors={"581B34","A12550","B74A15","966C00","196448","007979","0B487B","443485","6B3289","202735",
        "FF3547","FF5794","FF812C","FFD84B","39DA7F","00DEE1","339CFF","746AFF","BD82FF","9AA8BC",
        "FFB6AC","FFBFDF","FFD2AB","FFF4BE","ADFFC9","AEFFFF","B1DCFF","D2C5FF","F1CAFF","FFFFFF"}
    for i,hex in ipairs(colors) do
        local color=Color3.fromHex(hex)
        local choice=Box(pad,"TextButton",16+((i-1)%10)*32,201+math.floor((i-1)/10)*25,26,19,color,1,rgb(109,122,138))
        choice.Name="#"..hex
        choice.Activated:Connect(function()
            h,s,v=color:ToHSV()
            paintColor()
        end)
    end
    HidePicker=function()
        PickEnd()
        shade.Visible=false
        setting,refresh=nil,nil
    end
    OpenPicker=function(config,sync)
        setting,refresh=config,sync
        h,s,v=config.Color:ToHSV()
        before.BackgroundColor3=config.Color
        paintColor()
        shade.Visible=true
    end
    Button(pad,"Готово",150,285,84,26,function()
        if setting then
            setting.Color=Color3.fromHSV(h,s,v)
            refresh()
            UpdateHighlights()
        end
        HidePicker()
    end,"default")
    Button(pad,"Отмена",243,285,88,26,HidePicker)
    Button(dialog,"Закрыть",306,1,44,20,HidePicker,"close")
end

local pages,tabs={},{}
local activeIndex=1
local muted,accent=rgb(66,85,104),rgb(0,51,102)
local panel=Box(body,"Frame",164,0,460,397,white)
local sidebar=Box(body,"Frame",0,0,163,397,white)
local divider=Line(body,163,0,1,397,white)
local function Rule(parent,x,y,width)
    local r=Line(parent,x,y,width,1,white)
    Style(function(t) r.BackgroundColor3=t[11] end)
    r.BackgroundTransparency=0.24
    return r
end
local function Keycap(parent,key,x,y,w)
    local keybox=Box(parent,"Frame",x,y,w,21,white,3,rgb(139,155,167))
    Gloss(keybox,white,rgb(248,250,252),rgb(231,237,241),rgb(217,226,233))
    local label=Label(keybox,key,0,0,w,21,ink,14,true)
    Style(function(t)
        keybox.BackgroundColor3=t[13]
        keybox.UIStroke.Color=t[11]
    end)
    return label
end
local currentKey=defaultKey
local keyPrompt,keyButton,miniKey
local capturing=false
local railKey=Keycap(sidebar,"",15,353,56)
local function KeyMode(listening)
    capturing=listening
    railKey.Text=currentKey.Name
    if miniKey then miniKey.Text=currentKey.Name end
    if keyButton then keyButton.Text=listening and "..." or currentKey.Name end
    if keyPrompt then Write(keyPrompt,listening and "Нажмите клавишу" or "Открыть или скрыть окно") end
end
local function ShowPage(index)
    activeIndex=index
    KeyMode(false)
    for i,page in ipairs(pages) do
        page.Visible=i==index
        tabs[i]()
    end
end
do
    local sheen=Instance.new("UIGradient",sidebar)
    sheen.Rotation=90
    Style(function(t)
        GlassColor(glass.UIGradient,t)
        title.TextColor3=t[14]
        body.BackgroundColor3=t[6]
        panel.BackgroundColor3=t[7]
        divider.BackgroundColor3=t[11]
        local k=ColorSequenceKeypoint.new
        if t==night then
            sheen.Color=ColorSequence.new({k(0,rgb(37,39,44)),k(0.6,t[6]),k(1,rgb(20,22,25))})
        else
            sheen.Color=ColorSequence.new({k(0,t[12]),k(0.32,t[7]),k(1,t[12])})
        end
    end)
    local function pictogram(parent,id)
        local frame=Box(parent,"Frame",11,8,21,21)
        local function ball(x,y,d,c)
            local a=Box(frame,"Frame",x,y,d,d,white,d/2,c)
            Gloss(a,white,c,c,c)
            return a
        end
        local blue=rgb(36,115,190)
        if id==1 then
            local eye=Box(frame,"Frame",0,4,21,14,white,7,blue)
            Style(function(t) eye.BackgroundColor3=t==night and night.silver or white end)
            ball(5,5,11,blue)
            Box(frame,"Frame",8,8,5,5,rgb(11,52,103),3)
            Box(frame,"Frame",7,7,3,3,white,2)
        elseif id==2 then
            ball(5,5,11,rgb(238,153,15))
            for n=0,7 do
                local a=math.pi*n/4
                Line(frame,9+math.round(9*math.cos(a)),10+math.round(9*math.sin(a)),4,2,rgb(219,142,6),45*n)
            end
        elseif id==3 then
            local torso=Box(frame,"Frame",2,11,17,9,white,4,blue)
            Gloss(torso,rgb(156,220,255),rgb(53,143,230),blue,rgb(36,92,158))
            ball(6,0,9,rgb(216,146,81))
        else
            for j,c in ipairs({rgb(219,81,50),rgb(54,165,72),rgb(29,128,214),rgb(244,177,30)}) do
                ball(1+(j-1)%2*10,1+math.floor((j-1)/2)*10,8,c)
            end
        end
    end
    local navTitle=Label(sidebar,"Разделы",16,11,130,23,muted,15)
    navTitle.Font=Enum.Font.SourceSansSemibold
    for i,name in ipairs({"Подсветка","Визуал","Игрок","Оформление"}) do
        local tab=Box(sidebar,"TextButton",8,41+(i-1)*43,147,37,white,4,white)
        tab.Name=name
        local page=Box(panel,"Frame",0,0,460,397)
        page.Name=name
        pages[i]=page
        local gloss=Gloss(tab,white,white,white,white)
        pictogram(tab,i)
        local caption=Label(tab,name,41,0,105,37,ink,16)
        local hover=false
        local function render()
            local selected=i==activeIndex
            local t=themes[theme]
            local k=ColorSequenceKeypoint.new
            gloss.Color=ColorSequence.new({k(0,t[7]),k(0.55,t[12]),k(1,selected and t[3] or t[12])})
            tab.BackgroundTransparency=(selected or hover) and 0 or 1
            tab.UIStroke.Color=selected and t[4] or t[11]
            tab.UIStroke.Transparency=(selected or hover) and 0 or 1
            caption.Font=selected and Enum.Font.SourceSansSemibold or Enum.Font.SourceSans
            caption.TextColor3=selected and t[9] or t[8]
            if t==night then
                gloss.Color=selected and night.selected or night.hover
                tab.UIStroke.Color=selected and night.focus or night.edge
                caption.TextColor3=selected and t[14] or t[8]
            end
        end
        tabs[i]=render
        Style(render)
        tab.Activated:Connect(function() ShowPage(i) end)
        local function setHover(on)
            hover=on
            render()
        end
        tab.MouseEnter:Connect(function() setHover(true) end)
        tab.MouseLeave:Connect(function() setHover(false) end)
        tab.SelectionGained:Connect(function() setHover(true) end)
        tab.SelectionLost:Connect(function() setHover(false) end)
        local heading=Label(page,({"Подсветка","Визуальные эффекты","Перемещение","Оформление"})[i],19,9,420,33,accent,22)
        heading.Font=Enum.Font.SourceSansSemibold
    end
    Rule(sidebar,15,300,132)
    Keycap(sidebar,"Alt",15,317,56)
    Label(sidebar,"Курсор",81,316,78,23,ink,15)
    Label(sidebar,"Меню",81,352,78,23,ink,15)
    ShowPage(1)
end

local function Group(page,text,y,h,width)
    local group=Box(page,"Frame",20,y,420,h,nil,3,rgb(183,195,209))
    local caption=Label(group,text,9,-11,width,21,accent,15,true)
    caption.BackgroundTransparency=0
    caption.Font=Enum.Font.SourceSansSemibold
    Style(function(t)
        caption.BackgroundColor3=t[7]
        group.UIStroke.Color=t[11]
    end)
    return group
end
local refreshers,defaults={},{}

local function Check(parent, key, text, y, colorRow, x, width)
    local settings = Config[key]
    defaults[key] = table.clone(settings)
    local rowWidth=width or (colorRow and 174 or (key=="Fog" and 210 or 382))
    local row=Box(parent,"TextButton",x or 12,y,rowWidth,26)
    row.Name = text
    local square = Box(row,"Frame",2,6,14,14,white,nil,rgb(132,139,146))
    local inset = Box(square,"Frame",1,1,12,12,white)
    Gloss(inset,rgb(187,190,194),rgb(233,235,236),rgb(237,239,241),white,50)
    local tick = Box(square,"Frame",0,0,14,14)
    local blue = rgb(40,71,131)
    local markA=Line(tick,1,8,6,3,blue,46)
    local markB=Line(tick,4,6,10,3,blue,-54)
    Style(function(t)
        markA.BackgroundColor3=t[9]
        markB.BackgroundColor3=t[9]
    end)
    Label(row,text,24,0,rowWidth-24,26)
    local focused=false
    local function focus(on)
        focused=on
        local t=themes[theme]
        if t==night then
            square.UIStroke.Color=on and night.focus or rgb(104,111,123)
            square.BackgroundColor3=night.shadow
            inset.BackgroundColor3=on and rgb(59,76,109) or t[13]
        else
            square.UIStroke.Color=on and t[4] or rgb(132,139,146)
            square.BackgroundColor3=white
            inset.BackgroundColor3=on and t[12] or white
        end
    end
    Style(function() focus(focused) end)
    row.MouseEnter:Connect(function() focus(true) end)
    row.MouseLeave:Connect(function() focus(false) end)
    row.SelectionGained:Connect(function() focus(true) end)
    row.SelectionLost:Connect(function() focus(false) end)
    local preview,swatch,patch
    local function sync()
        tick.Visible = settings.Enabled
        if swatch then
            patch.BackgroundColor3=settings.Color
            preview.Text="#"..settings.Color:ToHex():upper()
        end
    end
    row.Activated:Connect(function()
        settings.Enabled = not settings.Enabled
        sync()
        if key == "DoorNoclip" then
            UpdateDoorCollision()
        elseif key == "WallNoclip" then
            UpdateWalls()

        else
            UpdateHighlights()
        end
    end)
    if colorRow then
        if key ~= "Grid" then
            countLabels[key] = Label(parent,"—",201,y,60,26,muted,15,true)
        end
        swatch=Box(parent,"TextButton",289,y+2,116,22,white,2,rgb(128,144,159))
        swatch.Name="Изменить цвет"
        Gloss(swatch,white,rgb(249,250,252),rgb(233,238,242),rgb(218,226,233))
        patch=Box(swatch,"Frame",5,4,25,14,settings.Color,1,rgb(119,131,150))
        Line(patch,1,1,23,1,white).BackgroundTransparency=0.45
        preview=Label(swatch,"",30,0,68,22,ink,14,true)
        preview.Font=Enum.Font.Code
        local left=Line(swatch,99,10,6,2,ink,42)
        local right=Line(swatch,103,10,6,2,ink,-42)
        local normal=swatch.UIGradient.Color
        local function highlight(on)
            local t=themes[theme]
            swatch.UIStroke.Color=on and (t==night and night.focus or t[4]) or t[11]
            swatch.BackgroundColor3=t==night and white or t[13]
            swatch.UIGradient.Color=t==night and (on and night.hover or night.button) or normal
        end
        Style(function(t)
            left.BackgroundColor3=t==night and t[8] or ink
            right.BackgroundColor3=left.BackgroundColor3
            patch.UIStroke.Color=t==night and night.edge or rgb(119,131,150)
            highlight(false)
        end)
        swatch.MouseEnter:Connect(function() highlight(true) end)
        swatch.MouseLeave:Connect(function() highlight(false) end)
        swatch.SelectionGained:Connect(function() highlight(true) end)
        swatch.SelectionLost:Connect(function() highlight(false) end)
        patch.Name="Patch"

        swatch.Activated:Connect(function() OpenPicker(settings,sync) end)
    end
    table.insert(refreshers, sync)
    sync()
end

local sliderStart,sliderMove,sliderRelease
local sliderDefaults = {}
local function StopSliding()
    if sliderRelease then sliderRelease() end
    sliderStart,sliderMove,sliderRelease=nil,nil,nil
end
local function Slider(parent,key,title,y,low,high,unit,apply)
    sliderDefaults[key]=Config[key]
    Label(parent,title,15,y,133,28,ink,15)
    local track=Box(parent,"TextButton",153,y,188,28)
    track.Name=title
    local rail=Box(track,"Frame",5,11,178,5,white,1,rgb(163,174,183))
    rail.Name="Rail"
    local warning=key=="Speed" and Instance.new("UIGradient",rail)
    local fill=Box(rail,"Frame",0,1,0,3,white,1)
    Gloss(fill,rgb(78,130,186),rgb(61,111,173),rgb(38,88,147),rgb(47,98,161))
    local notchX=5+math.round((sliderDefaults[key]-low)/(high-low)*178)
    local ticks={}
    for i=0,10 do
        local x=5+math.round(17.8*i)
        if math.abs(x-notchX)>3 then
            table.insert(ticks,Line(track,x,22,1,i%5==0 and 5 or 3,white))
        end
    end
    -- Отметка исходного значения отделена от бегунка одним пикселем.
    local notch=Box(track,"Frame",notchX-1,24,3,4,white,2)
    notch.Name="DefaultTick"
    notch.BackgroundTransparency=0.12
    local thumb=Box(track,"Frame",0,5,10,17,white,2,rgb(80,109,131))
    local gloss=Gloss(thumb,white,white,white,white)
    local ridge=Line(thumb,4,5,1,7,rgb(90,143,179))
    local shine=Line(thumb,6,5,1,7,white)
    local focused=false
    local function hot(on)
        focused=on
        local t=themes[theme]
        thumb.BackgroundColor3=on and (t==night and rgb(174,207,255) or t[12]) or white
        thumb.UIStroke.Color=t==night and (on and night.focus or night.edge) or t[4]
    end
    Style(function(t)
        local dark=t==night
        local neutral=dark and rgb(36,39,44) or rgb(226,229,231)
        fill.Visible=dark
        rail.UIStroke.Color=dark and night.edge or rgb(163,174,183)
        if warning then
            -- Оставляем градиент выше 50 видимым на всей шкале скорости.
            local start=(50-low)/(high-low)
            local k=ColorSequenceKeypoint.new
            warning.Color=ColorSequence.new({
                k(0,neutral),k(start,neutral),
                k(start+(1-start)*0.23,dark and rgb(80,45,53) or rgb(239,193,192)),
                k(start+(1-start)*0.6,dark and rgb(156,47,64) or rgb(206,84,91)),k(1,rgb(118,10,42))
            })
        else
            rail.BackgroundColor3=neutral
        end
        for _,tick in ipairs(ticks) do
            tick.BackgroundColor3=dark and night.edge or rgb(148,158,166)
        end
        notch.BackgroundColor3=dark and rgb(147,174,216) or t[4]
        ridge.BackgroundColor3=dark and rgb(73,81,95) or t[4]
        shine.BackgroundColor3=dark and rgb(192,201,215) or white
        if dark then
            gloss.Color=Finish(rgb(180,188,200),rgb(149,157,169),rgb(124,134,148),rgb(85,94,108))
        else
            local k=ColorSequenceKeypoint.new
            gloss.Color=ColorSequence.new({k(0,t[7]),k(0.46,t[12]),k(0.49,t[3]),k(1,t[4])})
        end
        hot(focused)
    end)
    local value=Label(parent,"",347,y,61,28,rgb(0,51,102),15,true)
    local function sync()
        local n = Config[key]
        local x=math.round((n-low)/(high-low)*178)
        thumb.Position=UDim2.fromOffset(x,5)
        fill.Size=UDim2.fromOffset(warning and math.min(x,math.round((50-low)/(high-low)*178)) or x,3)
        value.Text=(key=="Height" and string.format("%.1f",n/10) or tostring(n))..unit
    end
    local function set(n)
        Config[key]=math.clamp(math.round(n),low,high)
        sync()
        if apply then apply() end
    end
    local function move(x)
        local offset=(x-track.AbsolutePosition.X)/math.max(track.AbsoluteSize.X,1)
        set(low+(offset*188-5)/178*(high-low))
    end
    track.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            StopSliding()
            sliderStart,sliderMove,sliderRelease=input,move,function() hot(false) end
            hot(true)
            move(input.Position.X)
        elseif input.KeyCode==Enum.KeyCode.Left or input.KeyCode==Enum.KeyCode.DPadLeft then
            set(Config[key]-1)
        elseif input.KeyCode==Enum.KeyCode.Right or input.KeyCode==Enum.KeyCode.DPadRight then
            set(Config[key]+1)
        end
    end)
    track.MouseEnter:Connect(function() hot(true) end)
    track.MouseLeave:Connect(function() if sliderMove~=move then hot(false) end end)
    track.SelectionGained:Connect(function() hot(true) end)
    track.SelectionLost:Connect(function() hot(false) end)
    table.insert(refreshers,sync)
    sync()
end

do
    local people=Box(pages[1],"Frame",20,52,420,214,white,2,white)
    local header=Box(people,"Frame",0,0,420,26,white)
    Gloss(header,white,white,rgb(248,249,252),rgb(232,238,244))
    Style(function(t)
        people.BackgroundColor3=t[7]
        people.UIStroke.Color=t[11]
        header.BackgroundColor3=t[13]
    end)
    Label(header,"Категория",16,0,165,26,muted,15)
    Label(header,"Целей",194,0,73,26,muted,15,true)
    Label(header,"Цвет",274,0,146,26,muted,15,true)
    for _,x in ipairs({189,274}) do
        local separator=Line(people,x,1,1,212,white)
        separator.BackgroundTransparency=0.52
        Style(function(t) separator.BackgroundColor3=t[11] end)
    end
    Rule(people,0,26,420)
    for i,item in ipairs({{"Players","Игроки"},{"Monster","Монстр"},{"Bots","Боты"},
        {"Ghosts","Призраки"},{"Tasers","Электрошокеры"},{"Coins","Монеты"}}) do
        local y=29+31*(i-1)
        if i>1 then Rule(people,0,y-2,420).BackgroundTransparency=0.73 end
        Check(people,item[1],item[2],y,true)
    end
    local opt=Group(pages[1],"Отображение",291,89,107)
    Slider(opt,"Opacity","Заливка",13,0,100,"%",UpdateHighlights)
    Check(opt,"ThroughWalls","Сквозь стены",50,false,12,172)
    Check(opt,"Markers","Метки",50,false,213,196)
end

local visual=pages[2]
local gridBox=Group(visual,"Сетка под монстром",59,101,150)
Check(gridBox,"Grid","Показывать сетку",17,true)
Slider(gridBox,"Radius","Радиус сетки",55,4,28,"",UpdateHighlights)
local fogBox=Group(visual,"Туман у пола",187,58,107)
Check(fogBox,"Fog","Показывать туман",15)
local drawer=Box(fogBox,"Frame",0,49,420,121)
drawer.ClipsDescendants=true
local details=Box(fogBox,"TextButton",274,15,136,26)
details.Name="Настройки тумана"
local arrow=Box(details,"Frame",9,6,14,14)
local chevron1=Line(arrow,4,3,7,2,ink,45)
local chevron2=Line(arrow,4,7,7,2,ink,-45)
local summary=Label(details,"Свернуть",31,0,103,26,accent,15)
Style(function(t)
    chevron1.BackgroundColor3=t[9]
    chevron2.BackgroundColor3=t[9]
end)
local expanded,progress=true,1
local function DrawDrawer()
    local ease=progress*progress*(3-2*progress)
    drawer.Visible=progress>0
    drawer.Size=UDim2.fromOffset(420,math.round(120*ease))
    fogBox.Size=UDim2.fromOffset(420,58+math.round(120*ease))
    arrow.Rotation=90*ease
    Write(summary,expanded and "Свернуть" or "Настроить")
end
local function AnimateDrawer(dt)
    if progress==(expanded and 1 or 0) then return end
    progress=math.clamp(progress+(expanded and dt or -dt)*6,0,1)
    DrawDrawer()
end
details.Activated:Connect(function() expanded=not expanded end)
details.MouseEnter:Connect(function() summary.TextColor3=themes[theme]==night and night[14] or themes[theme][4] end)
details.MouseLeave:Connect(function() summary.TextColor3=themes[theme][9] end)
Rule(drawer,15,0,390)
Slider(drawer,"Density","Плотность",8,0,100,"%")
Slider(drawer,"Height","Высота",47,5,50,"")
Slider(drawer,"Drift","Скорость тумана",86,0,200,"%")
DrawDrawer()

local speedReadout
do
    local movement=Group(pages[3],"Скорость игрока",62,120,127)
    Slider(movement,"Speed","Скорость",20,0,80,"",function()
        ApplySpeed()
        UpdateReadouts()
    end)
    Rule(movement,15,65,390)
    Label(movement,"Текущая скорость",15,77,265,26,muted,15)
    speedReadout=Label(movement,"",345,77,66,26,accent,17,true)
    speedReadout.Font=Enum.Font.SourceSansSemibold
    local collisions=Group(pages[3],"Noclip",214,148,65)
    Check(collisions,"DoorNoclip","Двери",19)
    Check(collisions,"WallNoclip","Стены",58)
    Rule(collisions,15,99,390)
    Label(collisions,"Поставьте галочку, чтобы проходить насквозь.",15,108,389,26,muted,15)
end

do
    local choices=Group(pages[4],"Тема окна",59,141,96)
    -- В ночном режиме показываем оттенки светлых тем на приглушённом фоне.
    local previewTints={rgb(60,107,151),rgb(44,124,101),rgb(113,89,154)}
    for i,t in ipairs(themes) do
        local card=Box(choices,"TextButton",8+(i-1)*103,18,95,111,white,3,white)
        card.Name=t[1]
        local miniature=Box(card,"Frame",7,9,81,68,white,4,t[4])
        GlassColor(Gloss(miniature,white,white,white,white,65),t)
        local inner=Box(miniature,"Frame",4,15,73,48,t[7],1,t[4])
        local close=Box(miniature,"Frame",62,1,14,9,white,1)
        local heading=Line(miniature,8,6,43,2,t[14])
        local row1=Line(miniature,10,24,46,2,t[9])
        local row2=Line(miniature,10,31,32,2,t[10])
        heading.BackgroundTransparency=0.36
        row1.BackgroundTransparency,row2.BackgroundTransparency=0.32,0.42
        local sample=Box(miniature,"Frame",43,44,28,12,t[12],2,t[4])
        local mark=Box(card,"Frame",6,88,11,11,white,6,rgb(116,132,149))
        local active=Box(mark,"Frame",2,2,7,7,t[4],4)
        Label(card,t[1],21,82,73,23,ink,14)
        local hover=false
        local function render(current)
            local dark=current==night
            local selected=theme==i
            local dim=dark and t~=night
            local edge=dim and previewTints[i] or (t==night and night.edge or t[4])
            miniature.BackgroundColor3=dim and rgb(106,106,106) or white
            miniature.UIStroke.Color=edge
            inner.BackgroundColor3=dim and current[6] or t[7]
            inner.UIStroke.Color=edge
            close.BackgroundColor3=(dark or t==night) and rgb(114,56,53) or rgb(207,74,47)
            heading.BackgroundColor3=dim and night.shadow or t[14]
            row1.BackgroundColor3=dim and edge or t[9]
            row2.BackgroundColor3=dim and night.silver or t[10]
            sample.BackgroundColor3=dim and current[13] or t[12]
            sample.UIStroke.Color=edge
            mark.BackgroundColor3=dark and night.shadow or white
            active.BackgroundColor3=dark and current[9] or t[4]
            active.Visible=selected
            card.BackgroundColor3=(selected or hover) and current[12] or current[7]
            card.UIStroke.Color=selected and (dark and night.focus or current[4]) or current[11]
        end
        Style(render)
        local function focus(on)
            hover=on
            render(themes[theme])
        end
        card.MouseEnter:Connect(function() focus(true) end)
        card.MouseLeave:Connect(function() focus(false) end)
        card.SelectionGained:Connect(function() focus(true) end)
        card.SelectionLost:Connect(function() focus(false) end)
        card.Activated:Connect(function()
            theme=i
            Paint()
        end)
    end
    local languages=Group(pages[4],"Язык интерфейса",222,66,135)
    for i,name in ipairs({"Русский","English"}) do
        local code=i==1 and "ru" or "en"
        local button=Box(languages,"TextButton",17+198*(i-1),18,187,33,white,3,rgb(148,162,181))
        button.Name=name
        local ring=Box(button,"Frame",13,10,13,13,white,7,rgb(94,116,147))
        local mark=Box(ring,"Frame",3,3,7,7,white,4)
        Label(button,name,38,0,123,34,ink,15)
        Style(function(t)
            mark.Visible=language==code
            ring.BackgroundColor3=t==night and night.shadow or white
            mark.BackgroundColor3=t==night and t[9] or t[4]
            button.BackgroundColor3=language==code and t[12] or t[7]
            button.UIStroke.Color=language==code and (t==night and night.focus or t[4]) or t[11]
        end)
        button.Activated:Connect(function()
            language=code
            Paint()
        end)
    end
end

do
    local keys=Group(pages[4],"Клавиша меню",308,70,117)
    keyPrompt=Label(keys,"Открыть или скрыть окно",15,19,245,32,ink,15)
    local control=Button(keys,"",275,21,127,27,function()
        KeyMode(not capturing)
    end)
    control.Name="Клавиша меню"
    keyButton=control:FindFirstChildOfClass("TextLabel")
    KeyMode(false)
end
Rule(body,0,397,624)
do
    local line=Line(body,0,398,624,1,white)
    Style(function(t) line.BackgroundColor3=t==night and night.shadow or white end)
end
local footer=Label(body,"",17,404,365,31,muted,15)
UpdateReadouts=function()
    local hum=Humanoid()
    speedReadout.Text=hum and string.format("%.1f",hum.WalkSpeed) or "—"
    local people,items=0,0
    for _,entry in pairs(Highlights) do
        if entry.category=="Tasers" or entry.category=="Coins" then items+=1 else people+=1 end
    end
    footer.Text=T("Персонажи").."   "..people.."     |     "..T("Предметы").."   "..items
end
Style(UpdateReadouts)
Button(body,"Сбросить",397,407,99,26,function()
    theme,language,currentKey=defaultTheme,defaultLanguage,defaultKey
    KeyMode(false)
    for key,saved in pairs(defaults) do
        for field,value in pairs(saved) do Config[key][field]=value end
    end
    ReleaseSpeed()
    for key,value in pairs(sliderDefaults) do Config[key]=value end
    ApplySpeed()
    Paint()
    expanded=true
    UpdateWalls()
    for _,sync in ipairs(refreshers) do sync() end
    UpdateDoorCollision()
    UpdateHighlights()
end)

local alive = true
local connections = {}
local function Listen(signal, fn)
    table.insert(connections, signal:Connect(fn))
end

local drag, startPointer, startWindow
local function Place(x,y)
    local view = Gui.AbsoluteSize
    if view.X < 1 or view.Y < 1 then return end
    local s = math.min(1, (view.X-12)/W, (view.Y-12)/H)
    scale.Scale = math.max(0.1,s)
    x = math.clamp(x, 4, math.max(4,view.X-W*scale.Scale-4))
    y = math.clamp(y, 4, math.max(4,view.Y-H*scale.Scale-4))
    window.Position = UDim2.fromOffset(math.round(x),math.round(y))
end
local function FitWindow()
    Place(window.Position.X.Offset,window.Position.Y.Offset)
end
bar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        drag, startPointer, startWindow = input, input.Position, window.Position
    end
end)
Listen(Input.InputChanged,function(input)
    PickMove(input)
    if sliderStart and (sliderStart==input or (sliderStart.UserInputType==Enum.UserInputType.MouseButton1
        and input.UserInputType==Enum.UserInputType.MouseMovement)) then
        sliderMove(input.Position.X)
        return
    end
    if not drag then return end
    if input == drag or (drag.UserInputType == Enum.UserInputType.MouseButton1
        and input.UserInputType == Enum.UserInputType.MouseMovement) then
        local delta = input.Position - startPointer
        Place(startWindow.X.Offset + delta.X, startWindow.Y.Offset + delta.Y)
    end
end)
Listen(Input.InputEnded,function(input)
    PickEnd(input)
    if sliderStart==input or input.UserInputType==Enum.UserInputType.MouseButton1 then StopSliding() end
    if drag == input or input.UserInputType == Enum.UserInputType.MouseButton1 then drag = nil end
end)
Listen(Input.WindowFocusReleased, function()
    PickEnd()
    drag = nil
    StopSliding()
end)
Listen(Gui:GetPropertyChangedSignal("AbsoluteSize"), FitWindow)

-- Хоткей меняет только видимость окна. Alt и захват мыши остаются у игры.
local mini=Box(Gui,"TextButton",14,96,154,35,white,6,rgb(40,67,91))
mini.Name="Меню"
mini.ZIndex=3
local miniGlass=Gloss(mini,white,white,white,white,68)
local miniText=Label(mini,"Меню",21,0,59,35,ink,16,true)
miniText.Font=Enum.Font.SourceSansSemibold
miniKey=Keycap(mini,currentKey.Name,86,7,60)
local inset=Box(mini,"Frame",1,1,152,33,nil,5,white)
inset.UIStroke.Transparency=0.33
local grips={}
for i=0,1 do
    for j=0,2 do table.insert(grips,Line(mini,10+4*i,12+5*j,2,2,ink)) end
end
Style(function(t)
    local k=ColorSequenceKeypoint.new
    miniGlass.Color=ColorSequence.new({k(0,t[7]),k(0.47,t[2]),k(0.49,t[3]),k(1,t[2])})
    if t==night then miniGlass.Color=night.button end
    mini.UIStroke.Color=t==night and night.shadow or t[4]
    inset.UIStroke.Color=t==night and night.edge or white
    miniText.TextColor3=t[14]
    for _,dot in ipairs(grips) do dot.BackgroundColor3=t[9] end
    KeyMode(capturing)
end)
mini.MouseEnter:Connect(function() inset.UIStroke.Transparency=0 end)
mini.MouseLeave:Connect(function() inset.UIStroke.Transparency=0.33 end)
local function MoveMini(x,y)
    local view=Gui.AbsoluteSize
    mini.Position=UDim2.fromOffset(math.clamp(math.round(x),3,math.max(3,view.X-157)),
        math.clamp(math.round(y),3,math.max(3,view.Y-38)))
end
Listen(Gui:GetPropertyChangedSignal("AbsoluteSize"),function()
    MoveMini(mini.Position.X.Offset,mini.Position.Y.Offset)
end)
local press,origin,initial,moved
mini.InputBegan:Connect(function(input)
    if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
        press,origin,initial,moved=input,input.Position,mini.Position,false
    end
end)
Listen(Input.InputChanged,function(input)
    if not press or not mini.Visible then return end
    if input==press or (press.UserInputType==Enum.UserInputType.MouseButton1 and input.UserInputType==Enum.UserInputType.MouseMovement) then
        local delta=input.Position-origin
        if delta.X^2+delta.Y^2>=25 then moved=true end
        if moved then MoveMini(initial.X.Offset+delta.X,initial.Y.Offset+delta.Y) end
    end
end)
Listen(Input.InputEnded,function(input)
    if press==input or input.UserInputType==Enum.UserInputType.MouseButton1 then press=nil end
end)
Listen(Input.WindowFocusReleased,function()
    press=nil
    KeyMode(false)
end)
local function SetOpen(value)
    moved=false
    drag,press=nil,nil
    StopSliding()
    HidePicker()
    KeyMode(false)
    window.Visible,mini.Visible=value,not value
    if value then
        FitWindow()
        UpdateReadouts()
    else
        MoveMini(mini.Position.X.Offset,mini.Position.Y.Offset)
    end
end
mini.Activated:Connect(function(input)
    if moved and (not input or input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch) then return end
    SetOpen(true)
end)
local function Close() SetOpen(false) end
Button(glass,"Закрыть",W-55,1,46,21,Close,"close")
Button(body,"Скрыть",506,407,101,26,Close,"default")
Listen(Input.InputBegan,function(input,processed)
    if input.UserInputType~=Enum.UserInputType.Keyboard or Input:GetFocusedTextBox() then return end
    local key=input.KeyCode
    if capturing and key==Enum.KeyCode.Escape then
        KeyMode(false)
        return
    end
    if processed or key==Enum.KeyCode.LeftAlt or key==Enum.KeyCode.RightAlt or key==Enum.KeyCode.Unknown then return end
    if capturing then
        if #key.Name<=8 and key~=Enum.KeyCode.Tab and key~=Enum.KeyCode.Return then
            currentKey=key
            KeyMode(false)
        end
    elseif key==currentKey then
        SetOpen(not window.Visible)
    end
end)
Paint()

-- Нет сохранений на диск. Смена роли, карты или персонажа не меняет Config.
local lastWarning={}
local function RunStep(name,fn,...)
    local ok,problem=pcall(fn,...)
    if not ok then
        local now=os.clock()
        if not lastWarning[name] or now-lastWarning[name]>10 then
            lastWarning[name]=now
            warn("[WIN 7] "..name.." — "..tostring(problem))
        end
    end
end

local function RecoverGui()
    if not alive then return end
    local parent=LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if parent and Gui.Parent~=parent then
        local existing=parent:FindFirstChild(Gui.Name)
        if existing and existing~=Gui then return end
        Gui.Parent=parent
        FitWindow()
    end
    -- Во время вступительного ролика интерфейс скрывает сама игра.
    if gridLayer.Parent~=Gui then
        for model,g in pairs(grids) do
            g.container:Destroy()
            grids[model]=nil
        end
        gridLayer=Instance.new("Frame")
        gridLayer.Name="FloorProjection"
        gridLayer.Size=UDim2.fromScale(1,1)
        gridLayer.BackgroundTransparency=1
        gridLayer.Parent=Gui
    end
    gridLayer.Visible=true
    if Gui.Parent and not Gui.Enabled and not LocalPlayer:GetAttribute("Cutscene")
        and not LocalPlayer:GetAttribute("RevealBlack") and Storage:GetAttribute("Phase")~="Reveal" then
        Gui.Enabled=true
    end
end

local pending=false
local function QueueUpdate()
    if pending or not alive then return end
    pending=true
    task.defer(function()
        pending=false
        if not alive then return end
        RunStep("Window",RecoverGui)
        RunStep("Highlights",UpdateHighlights)
    end)
end
local function NewCharacter()
    if not alive then return end
    for _,g in pairs(grids) do
        g.refresh=0
        g.level=nil
        g.last=nil
    end
    RunStep("WalkSpeed",MaintainSpeed)
    QueueUpdate()
end

local playerEvents = {}
local function Unwatch(player)
    local list = playerEvents[player]
    if list then
        for _, c in ipairs(list) do c:Disconnect() end
        playerEvents[player] = nil
    end
end
local function Watch(player)
    Unwatch(player)
    playerEvents[player] = {
        player:GetPropertyChangedSignal("Character"):Connect(QueueUpdate),
        player:GetAttributeChangedSignal("Role"):Connect(QueueUpdate),
        player:GetAttributeChangedSignal("Ghost"):Connect(QueueUpdate),
        player:GetAttributeChangedSignal("InRound"):Connect(QueueUpdate)
    }
    QueueUpdate()
end
local function Cleanup()
    if not alive then return end
    alive = false
    Close()
    for _, connection in ipairs(connections) do connection:Disconnect() end
    for player in pairs(playerEvents) do Unwatch(player) end
    for model in pairs(Highlights) do RemoveHighlight(model) end
    ClearMist()
    ClearPickupGrids()
    for model,g in pairs(grids) do
        g.container:Destroy()
        grids[model]=nil
    end
    ReleaseSpeed()
    Config.WallNoclip.Enabled = false
    UpdateWalls()
    if effects then effects:Destroy() end
    Config.DoorNoclip.Enabled = false
    UpdateDoorCollision()
end

local playerGui = LocalPlayer:WaitForChild("PlayerGui")
local previous = playerGui:FindFirstChild(Gui.Name)
if previous and previous:IsA("ScreenGui") then
    local stop = previous:FindFirstChild("StopManager")
    if stop and stop:IsA("BindableFunction") then stop:Invoke() end
    previous:Destroy()
end
local stop = Instance.new("BindableFunction")
stop.Name = "StopManager"
stop.OnInvoke = Cleanup
stop.Parent = Gui
Listen(Gui.Destroying,Cleanup)
Listen(Gui.AncestryChanged,function()
    if alive and Gui.Parent==nil then QueueUpdate() end
end)
Listen(LocalPlayer:GetPropertyChangedSignal("Character"),NewCharacter)
Listen(LocalPlayer:GetAttributeChangedSignal("Role"),NewCharacter)
Listen(LocalPlayer:GetAttributeChangedSignal("Cutscene"),QueueUpdate)
Listen(LocalPlayer:GetAttributeChangedSignal("RevealBlack"),QueueUpdate)
Listen(Storage:GetAttributeChangedSignal("Phase"),QueueUpdate)
Gui.Parent = playerGui
ApplySpeed()
SetOpen(true)
Listen(RunService.PreSimulation,MaintainSpeed)
Listen(RunService.PostSimulation,MaintainSpeed)

Listen(RunService.RenderStepped,function(dt)
    RunStep("Ghosts",ShowGhosts)
    AnimateDrawer(dt)
    RunStep("Visual",VisualStep,dt)
end)
Listen(Players.PlayerAdded,Watch)
Listen(Players.PlayerRemoving,function(player)
    Unwatch(player)
    QueueUpdate()
end)
for _, player in ipairs(Players:GetPlayers()) do Watch(player) end
local function AffectsTarget(object)
    return object:IsA("Humanoid") or object.Name == "MonsterBody" or object.Name == "PaleCreature"
        or object.Name == "Body" or object.Name == "SuitShell" or object.Name == "Head"
        or object.Name == "TaserPickupView" or object.Name == "Taser" or object.Name == "Coin"
end
Listen(workspace.DescendantAdded,function(object)
    Track(object)
    if AffectsTarget(object) then QueueUpdate() end
end)
Listen(workspace.DescendantRemoving,function(object)
    Models[object] = nil
    RestoreWall(object)
    if Highlights[object] or AffectsTarget(object) then QueueUpdate() end
    local entry = doorOverrides[object]
    if entry then RestoreDoorPart(object, entry) end
end)
for _, object in ipairs(workspace:GetDescendants()) do Track(object) end

-- Страховочная проверка также подхватывает поздние атрибуты, удалённые
-- эффекты, загруженные заново ворота и смену Adornee без перезапуска.
local function RefreshSession()
    RunStep("Window",RecoverGui)
    if Config.DoorNoclip.Enabled then RunStep("Doors",UpdateDoorCollision) end
    if Config.WallNoclip.Enabled then RunStep("Walls",UpdateWalls) end
    RunStep("Highlights",UpdateHighlights)
end
while alive do
    RefreshSession()
    task.wait(Config.UpdateInterval)
end
