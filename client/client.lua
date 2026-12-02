local activeVehicle = false
local vehicleThreadStarted = false

local function canTrackVehicle(vehicle)
  if not vehicle or vehicle == 0 or not DoesEntityExist(vehicle) then return false end
  if cache.seat ~= -1 then return false end

  local vehicleClass = GetVehicleClass(vehicle)
  return vehicleClass ~= 13 and vehicleClass ~= 14 and vehicleClass ~= 15
    and vehicleClass ~= 16 and vehicleClass ~= 17 and vehicleClass ~= 21
end

local function sendToNui(data)
  if GetResourceState("jg-hud") == "started" then
    SendNUIMessage({ type = "hide" })
    return
  end

  if Config.ShowMileage then SendNUIMessage(data) end
end

local function stopTracking()
  if not activeVehicle then return end

  activeVehicle = false
  TriggerServerEvent("jg-vehiclemileage:server:finish-tracking")
  sendToNui({ type = "hide" })
end

local function startVehicleThread()
  if vehicleThreadStarted then return end
  vehicleThreadStarted = true

  CreateThread(function()
    while true do
      local vehicle = cache.vehicle

      if not canTrackVehicle(vehicle) then
        stopTracking()
        break
      end

      local netId = VehToNet(vehicle)
      if netId == 0 then
        stopTracking()
        break
      end

      activeVehicle = vehicle
      TriggerServerEvent("jg-vehiclemileage:server:track-tick", netId)

      local mileage = Entity(vehicle).state?.vehicleMileage
      if mileage then
        sendToNui({
          type = "show",
          value = tonumber(string.format("%.1f", mileage)),
          unit = Config.Unit,
          position = Config.Position
        })
      end

      Wait(1000)
    end

    vehicleThreadStarted = false
  end)
end

lib.onCache("vehicle", function()
  if canTrackVehicle(cache.vehicle) then
    startVehicleThread()
  else
    stopTracking()
  end
end)

lib.onCache("seat", function()
  if canTrackVehicle(cache.vehicle) then
    startVehicleThread()
  else
    stopTracking()
  end
end)

-- Handle resource starts when the player is already driving.
CreateThread(function()
  if canTrackVehicle(cache.vehicle) then startVehicleThread() end
end)

RegisterNetEvent("jg-vehiclemileage:client:confirmTripReset", function()
  if not canTrackVehicle(cache.vehicle) then
    lib.notify({ description = "You must be driving to reset the trip meter.", type = "error" })
    return
  end

  local response = lib.alertDialog({
    header = "Reset trip meter",
    content = "Are you sure you want to reset this vehicle's trip meter?",
    centered = true,
    cancel = true,
  })

  if response ~= "confirm" then return end

  local success = lib.callback.await("jg-vehiclemileage:server:reset-trip", false)

  if not success then
    lib.notify({ description = "Unable to reset this vehicle's trip meter.", type = "error" })
    return
  end

  lib.notify({ description = "Trip meter reset.", type = "success" })
end)

--------------------
-- CLIENT EXPORTS --
--------------------

---@return number|false mileageKm
exports("getMileage", function()
  if not cache.vehicle then return false end
  return Entity(cache.vehicle).state?.vehicleMileage or 0
end)

---@param ent integer
---@return number|false mileageKm
exports("getMileageByEntity", function(ent)
  if not ent or ent == 0 then return false end
  if not DoesEntityExist(ent) or not IsEntityAVehicle(ent) then return false end
  return Entity(ent).state?.vehicleMileage or 0
end)

---@param ent integer
---@return number|false tripMileageKm
exports("getTripMileageByEntity", function(ent)
  if not ent or ent == 0 then return false end
  if not DoesEntityExist(ent) or not IsEntityAVehicle(ent) then return false end
  return Entity(ent).state?.vehicleTripMileage or 0
end)

---@param plate string
---@return number|false mileageKm
exports("getMileageByPlate", function(plate)
  if not plate or plate == "" then return false end
  return lib.callback.await("jg-vehiclemileage:server:get-mileage", false, plate)
end)

---@return "miles"|"kilometers"
exports("getUnit", function() return Config.Unit end)
exports("GetUnit", function() return Config.Unit end) --!! DEPRECATED alias of getUnit
