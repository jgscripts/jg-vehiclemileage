local vehicleTrackers = {}
local vehicleLocks = {}
local activeVehicleBySource = {}
local lastTickBySource = {}
local tripResetCooldownBySource = {}

local function normalizePlate(plate)
  if type(plate) ~= "string" then return false end
  return string.gsub(plate, "^%s*(.-)%s*$", "%1")
end

local function acquireVehicleLock(plate)
  while vehicleLocks[plate] do Wait(0) end
  vehicleLocks[plate] = true
end

local function releaseVehicleLock(plate)
  vehicleLocks[plate] = nil
end

local function getMileageInKmByPlate(plate)
  plate = normalizePlate(plate)
  if not plate or plate == "" then return false end

  local mileageKm = MySQL.scalar.await("SELECT mileage FROM " .. Framework.VehiclesTable .. " WHERE plate = ?", { plate })
  return mileageKm and tonumber(mileageKm) or 0
end

local function getMileageDataByPlate(plate)
  plate = normalizePlate(plate)
  if not plate or plate == "" then return false end

  local result = MySQL.single.await("SELECT mileage, trip_mileage FROM " .. Framework.VehiclesTable .. " WHERE plate = ?", { plate })
  if not result then
    return { mileage = 0, tripMileage = 0, persisted = false }
  end

  return {
    mileage = tonumber(result.mileage) or 0,
    tripMileage = tonumber(result.trip_mileage) or 0,
    persisted = true,
  }
end

local function setVehicleState(vehicle, tracker)
  if not DoesEntityExist(vehicle) then return end

  local state = Entity(vehicle).state
  local mileage = tonumber(string.format("%.1f", tracker.mileage))
  local tripMileage = tonumber(string.format("%.1f", tracker.tripMileage))

  if state.vehicleMileage ~= mileage then
    state:set("vehicleMileage", mileage, true)
  end

  if state.vehicleTripMileage ~= tripMileage then
    state:set("vehicleTripMileage", tripMileage, true)
  end
end

local function getTracker(plate, vehicle)
  local tracker = vehicleTrackers[plate]
  if tracker then
    if tracker.vehicle ~= vehicle then
      tracker.vehicle = vehicle
      tracker.lastCoords = GetEntityCoords(vehicle)
      tracker.lastTickAt = GetGameTimer()
    end
    return tracker
  end

  local mileageData = getMileageDataByPlate(plate)
  if not mileageData then return false end

  tracker = {
    plate = plate,
    vehicle = vehicle,
    mileage = mileageData.mileage,
    tripMileage = mileageData.tripMileage,
    persisted = mileageData.persisted,
    lastPersistedMileage = mileageData.mileage,
    lastPersistedTripMileage = mileageData.tripMileage,
    lastCoords = GetEntityCoords(vehicle),
    lastTickAt = GetGameTimer(),
  }

  vehicleTrackers[plate] = tracker
  setVehicleState(vehicle, tracker)
  return tracker
end

local function persistTracker(tracker)
  if not tracker.persisted then return true end

  local result = MySQL.update.await(
    "UPDATE " .. Framework.VehiclesTable .. " SET mileage = ?, trip_mileage = ? WHERE plate = ?",
    { tracker.mileage, tracker.tripMileage, tracker.plate }
  )

  if result == nil then return false end

  tracker.lastPersistedMileage = tracker.mileage
  tracker.lastPersistedTripMileage = tracker.tripMileage
  return true
end

local function flushSourceVehicle(src)
  local active = activeVehicleBySource[src]
  if not active then return end

  activeVehicleBySource[src] = nil
  local tracker = vehicleTrackers[active.plate]
  if not tracker then return end

  acquireVehicleLock(active.plate)
  if DoesEntityExist(tracker.vehicle) then
    tracker.lastCoords = GetEntityCoords(tracker.vehicle)
    tracker.lastTickAt = GetGameTimer()
  end
  persistTracker(tracker)
  releaseVehicleLock(active.plate)
end

lib.callback.register("jg-vehiclemileage:server:get-mileage", function(_, plate)
  return getMileageInKmByPlate(plate)
end)

lib.callback.register("jg-vehiclemileage:server:get-mileage-data", function(_, plate)
  return getMileageDataByPlate(plate)
end)

RegisterNetEvent("jg-vehiclemileage:server:track-tick", function(netId)
  local src = source
  if type(netId) ~= "number" or netId % 1 ~= 0 then return end

  local now = GetGameTimer()
  if lastTickBySource[src] and now - lastTickBySource[src] < 800 then return end

  local vehicle = NetworkGetEntityFromNetworkId(netId)
  if vehicle == 0 or not DoesEntityExist(vehicle) or GetEntityType(vehicle) ~= 2 then return end

  local ped = GetPlayerPed(src)
  if ped == 0 or GetPedInVehicleSeat(vehicle, -1) ~= ped then return end

  local plate = normalizePlate(GetVehicleNumberPlateText(vehicle))
  if not plate or plate == "" or #plate > 16 then return end

  local previousActive = activeVehicleBySource[src]
  if previousActive and (previousActive.plate ~= plate or previousActive.vehicle ~= vehicle) then
    flushSourceVehicle(src)
  end

  lastTickBySource[src] = now
  acquireVehicleLock(plate)

  ped = GetPlayerPed(src)
  if ped == 0 or GetPedInVehicleSeat(vehicle, -1) ~= ped then
    releaseVehicleLock(plate)
    return
  end

  now = GetGameTimer()

  local tracker = getTracker(plate, vehicle)
  if not tracker then
    releaseVehicleLock(plate)
    return
  end

  local coords = GetEntityCoords(vehicle)
  local elapsedMs = now - tracker.lastTickAt
  local distance = #(coords - tracker.lastCoords)

  -- Ignore long gaps and implausible teleports; the current position becomes the next baseline.
  if elapsedMs > 0 and elapsedMs <= 5000 and distance <= (elapsedMs / 1000 * 100) + 5 then
    local distanceKm = distance / 1000
    tracker.mileage = tracker.mileage + distanceKm
    tracker.tripMileage = tracker.tripMileage + distanceKm
  end

  tracker.lastCoords = coords
  tracker.lastTickAt = now
  tracker.vehicle = vehicle
  setVehicleState(vehicle, tracker)
  activeVehicleBySource[src] = { plate = plate, vehicle = vehicle }

  if math.abs(tracker.mileage - tracker.lastPersistedMileage) >= 3
    or math.abs(tracker.tripMileage - tracker.lastPersistedTripMileage) >= 3 then
    persistTracker(tracker)
  end

  releaseVehicleLock(plate)
end)

RegisterNetEvent("jg-vehiclemileage:server:finish-tracking", function()
  local src = source
  local active = activeVehicleBySource[src]
  if not active then return end

  local ped = GetPlayerPed(src)
  if ped ~= 0 then
    local currentVehicle = GetVehiclePedIsIn(ped, false)
    if currentVehicle == active.vehicle and GetPedInVehicleSeat(active.vehicle, -1) == ped then return end
  end

  flushSourceVehicle(src)
  lastTickBySource[src] = nil
end)

lib.callback.register("jg-vehiclemileage:server:reset-trip", function(src)
  if type(src) ~= "number" or src <= 0 then return false end

  local now = GetGameTimer()
  if tripResetCooldownBySource[src] and tripResetCooldownBySource[src] > now then return false end

  local ped = GetPlayerPed(src)
  if ped == 0 then return false end

  local vehicle = GetVehiclePedIsIn(ped, false)
  if vehicle == 0 or not DoesEntityExist(vehicle) or GetPedInVehicleSeat(vehicle, -1) ~= ped then return false end

  local plate = normalizePlate(GetVehicleNumberPlateText(vehicle))
  if not plate or plate == "" then return false end

  tripResetCooldownBySource[src] = now + 3000
  acquireVehicleLock(plate)

  local tracker = getTracker(plate, vehicle)
  if not tracker then
    releaseVehicleLock(plate)
    return false
  end

  -- Re-check after any database wait while holding the vehicle lock.
  ped = GetPlayerPed(src)
  if ped == 0 or GetVehiclePedIsIn(ped, false) ~= vehicle or GetPedInVehicleSeat(vehicle, -1) ~= ped then
    releaseVehicleLock(plate)
    return false
  end

  if tracker.persisted then
    local result = MySQL.update.await(
      "UPDATE " .. Framework.VehiclesTable .. " SET trip_mileage = 0 WHERE plate = ?",
      { plate }
    )
    if result == nil then
      releaseVehicleLock(plate)
      return false
    end
  end

  tracker.tripMileage = 0
  tracker.lastPersistedTripMileage = 0
  tracker.lastCoords = GetEntityCoords(vehicle)
  tracker.lastTickAt = GetGameTimer()
  setVehicleState(vehicle, tracker)
  releaseVehicleLock(plate)
  return true
end)

lib.addCommand("tripreset", {
  help = "Reset the trip meter for your current vehicle.",
}, function(src)
  if src <= 0 then return end
  TriggerClientEvent("jg-vehiclemileage:client:confirmTripReset", src)
end)

AddEventHandler("playerDropped", function()
  local src = source
  flushSourceVehicle(src)
  lastTickBySource[src] = nil
  tripResetCooldownBySource[src] = nil
end)

--------------------
-- SERVER EXPORTS --
--------------------

---@param ent integer
---@return number|false mileageKm
exports("getMileageByEntity", function(ent)
  if not ent or ent == 0 or not DoesEntityExist(ent) or GetEntityType(ent) ~= 2 then return false end
  return Entity(ent).state?.vehicleMileage or 0
end)

---@param ent integer
---@return number|false tripMileageKm
exports("getTripMileageByEntity", function(ent)
  if not ent or ent == 0 or not DoesEntityExist(ent) or GetEntityType(ent) ~= 2 then return false end
  return Entity(ent).state?.vehicleTripMileage or 0
end)

---@param plate string
---@return number|false mileageKm
exports("getMileageByPlate", function(plate)
  return getMileageInKmByPlate(plate)
end)

---@return "miles"|"kilometers"
exports("getUnit", function() return Config.Unit end)

---!! DEPRECATED, use getMileageByPlate
---@deprecated
---@param plate string
---@return number|false, string
exports("GetMileage", function(plate)
  local vehicle = MySQL.single.await("SELECT mileage FROM " .. Framework.VehiclesTable .. " WHERE plate = ?", { plate })
  if not vehicle then return false end
  return tonumber(vehicle.mileage), Config.Unit
end)
