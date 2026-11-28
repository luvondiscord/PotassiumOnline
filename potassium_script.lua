--!nocheck
-- Potassium Web Bridge Connector v1.0
-- Put in %localappdata%\Potassium\autoexec\connector.lua
-- or paste into Potassium and execute once.

local BRIDGE_URL = "ws://127.0.0.1:8765/ws"

local Players     = game:GetService("Players")
local LogService  = game:GetService("LogService")
local HttpService = game:GetService("HttpService")

-- ── find a WebSocket implementation (varies per executor) ─────────────
local wsConnect
pcall(function() wsConnect = syn.websocket.connect end)
if not wsConnect then pcall(function() wsConnect = WebSocket.connect end) end
if not wsConnect then pcall(function() wsConnect = websocket.connect end) end
if not wsConnect then
    error("[Potassium Web Bridge] Executor has no WebSocket client. Use a supported executor.")
end

-- ── identity ──────────────────────────────────────────────────────────
local myName, myUserId = "Potassium", nil
pcall(function()
    if Players.LocalPlayer then
        myName   = Players.LocalPlayer.Name
        myUserId = Players.LocalPlayer.UserId
    end
end)
local myPlaceId = game.PlaceId

-- ── state ─────────────────────────────────────────────────────────────
local ws
local logsEnabled = true

local function encode(t) return HttpService:JSONEncode(t) end
local function decode(s) return HttpService:JSONDecode(s) end

-- Tolerant Send (some executors expose :Send, some :send)
local function wsSend(sock, text)
    if not sock then return false end
    local ok = pcall(function() sock:Send(text) end)
    if not ok then ok = pcall(function() sock:send(text) end) end
    return ok
end

local function send(obj)
    if not ws then return end
    return wsSend(ws, encode(obj))
end

-- ── log forwarding ────────────────────────────────────────────────────
LogService.MessageOut:Connect(function(msg, msgType)
    if not logsEnabled or not ws then return end
    local level = "info"
    if msgType == Enum.MessageType.MessageWarning then
        level = "warn"
    elseif msgType == Enum.MessageType.MessageError then
        level = "error"
    end
    send({ type = "log", level = level, message = tostring(msg) })
end)

-- ── execute incoming code ────────────────────────────────────────────
local function runCode(msg)
    local ok, err = pcall(function()
        local fn, perr = loadstring(msg.code, "=PotassiumWeb")
        if not fn then error(perr, 0) end
        return fn()
    end)
    local errMsg = nil
    if not ok then errMsg = tostring(err) end
    send({ type = "result", id = msg.id, ok = ok, error = errMsg })
end

local function onMessage(raw)
    local ok, msg = pcall(decode, raw)
    if not ok or type(msg) ~= "table" then return end

    if msg.type == "execute" then
        task.spawn(runCode, msg)
    elseif msg.type == "config" then
        logsEnabled = msg.logs ~= false
    end
    -- "pong" → ignore
end

-- ── event hook (OnMessage / OnClose / OnError), tolerant of casing ──
local function hook(sock, evtName, handler)
    local evt = sock[evtName]
    if not evt then return end
    local ok = pcall(function() evt:Connect(handler) end)
    if not ok then pcall(function() evt:connect(handler) end) end
end

local function attach(sock)
    hook(sock, "OnMessage", onMessage)
    hook(sock, "OnClose", function()
        if ws == sock then ws = nil end
    end)
    hook(sock, "OnError", function() end)
end

local function connect()
    local ok, sock = pcall(wsConnect, BRIDGE_URL)
    if not ok or not sock then return false end
    ws = sock
    attach(sock)
    send({
        type = "hello",
        role = "executor",
        name = myName,
        userId = myUserId,
        placeId = myPlaceId,
    })
    return true
end

-- ── keep-alive ping ─────────────────────────────────────────────────
task.spawn(function()
    while true do
        task.wait(20)
        if ws then send({ type = "ping" }) end
    end
end)

-- ── auto-reconnect ──────────────────────────────────────────────────
task.spawn(function()
    while true do
        if not ws then
            local ok = connect()
            if not ok then task.wait(3) end
        end
        task.wait(2)
    end
end)