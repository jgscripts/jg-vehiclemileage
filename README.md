# JG Scripts Vehicle Mileage v2 (QB/QBox/ESX/Custom)

<img src="https://github.com/user-attachments/assets/55065901-7859-4de3-bc75-1330d41128cb" alt="vehicle-mileage" style="width:200px;"/>

A simple script for QBCore, QBox & ESX to show your vehicle's mileage in-game. When driving a vehicle that is owned (stored in the database), you will see an odometer in the bottom right of the screen. You can configure it to use miles or kilometers.

## Installation

You can find the upstream installation guide here: https://docs.jgscripts.com/vehicle-mileage/installation

## Dependencies

- QBCore/QBox/ESX (or pretty easy to use a custom framework)
- [ox_lib](https://github.com/overextended/ox_lib)
- [oxmysql](https://github.com/overextended/oxmysql)

## Custom Framework

If you are not using QBCore, Qbox or ESX and are instead running a custom framework or no framework, see the guide: https://docs.jgscripts.com/vehicle-mileage/custom-framework

## Exports

- Client exports: https://docs.jgscripts.com/vehicle-mileage/exports/client-exports
- Server exports: https://docs.jgscripts.com/vehicle-mileage/exports/server-exports

## Changes in this fork

This fork adds a persistent trip meter and moves mileage accumulation to the server.

### Server-side tracking

- The client sends a tracking tick without a plate or mileage total.
- The server checks that the sender is currently driving the reported vehicle and measures its displacement from server-side coordinates.
- Long sampling gaps and implausible movement are ignored.
- State bags publish the odometer and trip readings to clients.

### Persistent trip meter

Trip distance is stored per vehicle in the new `trip_mileage` database column. It remains saved across driver changes and resource/server restarts until a driver resets it.

- Use `/tripreset` while driving. ox_lib asks for confirmation, then the server validates the active driver and resets that vehicle's Trip.
- Registered vehicles save both readings after each 3 km of change and when tracking ends.
- Vehicles without a row in the configured vehicle table are tracked temporarily and are not written to the database.
- Apply the matching SQL installer in `install/` before using persistent Trip: `run-qb.sql` for QBCore/Qbox or `run-esx.sql` for ESX.

### Trip export

`getTripMileageByEntity(vehicle)` is available as a client and server export and returns the current vehicle's Trip reading.

Client example:

```lua
local trip = exports["jg-vehiclemileage"]:getTripMileageByEntity(vehicle)
```

Server example:

```lua
local trip = exports["jg-vehiclemileage"]:getTripMileageByEntity(vehicle)
```

## Our other work

JG Scripts makes the #1 most popular vehicle scripts for FiveM. You can see the entire collection here: https://jgscripts.com/scripts
