
local function Notify(msg) local s = "[BNTMOD VIP New] " .. tostring(msg)
pcall(function() if _G.BNTMODNotify then _G.BNTMODNotify(s) end end)
pcall(function() local sh = import("ScriptHelperClient") if sh and
sh.AddOnScreenDebugMessage then sh.AddOnScreenDebugMessage(s, -1, 3.0, {R=1,
G=1, B=0, A=1}, {X=1.2, Y=1.2}) end end) print(s) end

local _slua = rawget(_G, "slua")
local function Valid(obj) if not obj then return false end if _slua and
_slua.isValid then local ok, v = pcall(_slua.isValid, obj) if not ok or not v
then return false end end return true end

local BRPlayerCharacterBase = {
  ServerRPC = {},
  ClientRPC = {},
  MulticastRPC = {}
}
BRPlayerCharacterBase.ServerRPC.ServerRPC_NearDeathGiveupRescue = { Reliable = true, Params = {} }
BRPlayerCharacterBase.ServerRPC.ServerRPC_CarryDeadBox = { Reliable = true, Params = { UEnums.EPropertyClass.Object } }
BRPlayerCharacterBase.ServerRPC.RPC_Server_GmPlayAction = { Reliable = true, Params = { UEnums.EPropertyClass.Int } }
BRPlayerCharacterBase.MulticastRPC.MulticastRPC_GmPlayAction = { Reliable = true, Params = { UEnums.EPropertyClass.Int } }
BRPlayerCharacterBase.ClientRPC.RPC_Client_SetShouldCheckPassWall = { Reliable = true, Params = { UEnums.EPropertyClass.Bool } }

local ENetRole = import("ENetRole")
local EPawnState = import("EPawnState")
local GameplayData = require("GameLua.GameCore.Data.GameplayData")
local GamePlayTools = require("GameLua.Mod.BaseMod.Common.GamePlayTools")

local KismetSystemLibrary = import("KismetSystemLibrary")
local packageName = KismetSystemLibrary.GetGameBundleId()

if packageName ~= "com.tencent.ig" and packageName ~= "com.pubg.krmobile" and packageName ~= "com.rekoo.pubgm" and packageName ~= "com.vng.pubgmobile" and packageName ~= "com.tencent.igfit" then
    return
end
    
function BRPlayerCharacterBase:ctor() end

function BRPlayerCharacterBase:_PostConstruct()
  BRPlayerCharacterBase.__super._PostConstruct(self)
  self:InitAddSpecialMoveInfo()
  self.bCanNearDeathGiveup = true
end

function BRPlayerCharacterBase:ReceiveBeginPlay()
  BRPlayerCharacterBase.__super.ReceiveBeginPlay(self)
  self:AddControlEvent(self, "MovementModeChangedDelegate", self.HandleOnMovementModeChangedNew, self)
  if self:HasAuthority() and self:CheckAddCheckFallingDistanceComponent() then
    local CheckFallingDistanceComponent_C = import("CheckFallingDistanceComponent")
    if slua.isValid(CheckFallingDistanceComponent_C) and not slua.isValid(self:GetComponentByClass(CheckFallingDistanceComponent_C)) then
      Game:AddComponent(CheckFallingDistanceComponent_C, self, "CheckFallingDistanceComponent")
    end
  end
  if slua.isValid(self.STCharacterMovement) then
    self.STCharacterMovement.bPositiveBlowUp = true
  end
  if self.Role == ENetRole.ROLE_AutonomousProxy then
    self:AddControlEvent(self, "OnPawnStateDisabled", self.OnPawnStateChange, self)
    self:AddControlEvent(self, "OnPawnStateEnabled", self.OnPawnStateChange, self)
    self:AddControlEventConditionOnly(self, "OnAttrChangeEventDelegate", { AttrName = { "bCanSelfRescue" } }, self.CharacterAttrChangeEvent, self)
  end
  if Client then
    GameplayData.AddCharacter(self.Object)
    self:AddControlEvent(self, "OnAttachedToVehicle", self.HandleOnAttachedToVehicle, self)
    self:AddControlEvent(self, "OnDetachedFromVehicle", self.HandleOnDetachedFromVehicle, self)
  else
    self:AddCommonEventWithConditions(EVENTTYPE_INGAME_NORMAL, EVENTID_GAME_MODE_STATE_CHANGE, { [1] = "FinishedState" }, self.HandleFinishedState, self)
  end
end

function BRPlayerCharacterBase:HandleOnAttachedToVehicle(uVehicle)
  if not slua.isValid(uVehicle) then return end
  if self.Role == ENetRole.ROLE_SimulatedProxy then
    self:ClearAttachToVehicleTimer()
    self.nUpdatePlayerAttachToVehicleCount = 0
    self.nUpdatePlayerAttachToVehicleTimer = self:AddGameTimer(5, true, function()
      if slua.isValid(self.Object) and slua.isValid(uVehicle) then self:UpdatePlayerAttachToVehicle(uVehicle) end
    end)
    self.nFixMeshContainerTimer = self:AddGameTimer(3, true, function()
      if slua.isValid(self.Object) and slua.isValid(uVehicle) then self:FixMeshContainerOffsetIfNeeded(uVehicle) end
    end)
  end
end

function BRPlayerCharacterBase:HandleOnDetachedFromVehicle(uLastVehicle)
  if not slua.isValid(uLastVehicle) then return end
  if self.Role == ENetRole.ROLE_SimulatedProxy then
    self:ClearAttachToVehicleTimer()
    self.nUpdatePlayerAttachToVehicleCount = 0
  end
end

function BRPlayerCharacterBase:UpdatePlayerAttachToVehicle(uVehicle)
  if not slua.isValid(self.Object) or not slua.isValid(uVehicle) then return end
  if not slua.isValid(self.CapsuleComponent) or not slua.isValid(self.Mesh) or not slua.isValid(self.MeshContainer) then return end
  if not slua.isValid(self:GetCurrentVehicle()) then return end
  if Game:IsDriver(self.Object) then return end
  if not self.nUpdatePlayerAttachToVehicleCount then self.nUpdatePlayerAttachToVehicleCount = 0 end
  local ESTEPoseState = import("ESTEPoseState")
  local bStand = self.PoseState == ESTEPoseState.Stand
  local uActorRelativeLocation = self.CapsuleComponent:GetRelativeTransform():GetLocation()
  local uMeshRelativeLocation = self.Mesh:GetRelativeTransform():GetLocation()
  local uMeshContainerRelativeLocationZ = self.MeshContainer:GetRelativeTransform():GetLocation().Z
  local nCapsuleRadius = self.CapsuleComponent:GetScaledCapsuleRadius()
  local nCapsuleHalfHeight = self.CapsuleComponent:GetScaledCapsuleHalfHeight()
  local uMeshContainerExpectedZ = -1 * self.StandHalfHeight
  local nExpectedCapsuleRadius = self.StandRadius
  local nExpectedCapsuleHalfHeight = self.StandHalfHeight
  local uMeshExpectedRL = FVector(0, 0, 0)
  local uActorExpectedRL = FVector(0, 0, self.StandHalfHeight)
  local nTolerance = 1.0
  local bCapsuleRLCorrect = uActorRelativeLocation:Equals(uActorExpectedRL, nTolerance)
  local bMeshRLCorrect = uMeshRelativeLocation:Equals(uMeshExpectedRL, nTolerance)
  local bMeshContainerRLCorrect = nTolerance > math.abs(uMeshContainerRelativeLocationZ - uMeshContainerExpectedZ)
  local bCapsuleRadiusCorrect = nTolerance > math.abs(nCapsuleRadius - nExpectedCapsuleRadius)
  local bCapsuleHalfHeightCorrect = nTolerance > math.abs(nCapsuleHalfHeight - nExpectedCapsuleHalfHeight)
  local bAllCorrect = bStand and bCapsuleRLCorrect and bMeshRLCorrect and bMeshContainerRLCorrect and bCapsuleRadiusCorrect and bCapsuleHalfHeightCorrect
  if not bAllCorrect then
    self.nUpdatePlayerAttachToVehicleCount = self.nUpdatePlayerAttachToVehicleCount + 1
  else
    self.nUpdatePlayerAttachToVehicleCount = 0
  end
  if self.nUpdatePlayerAttachToVehicleCount >= 3 and not bAllCorrect then
    local GameplayData = require("GameLua.GameCore.Data.GameplayData")
    local uPlayerController = GameplayData.GetPlayerController()
    if uPlayerController.ReportCrashKitFeature and uPlayerController.ReportCrashKitFeature.ReportCharacterAttachedOnVehicleException then
      local sReportInfo = string.format("VehicleShapeType:%s PlayerKey:%s", tostring(uVehicle.VehicleShapeType), tostring(self.PlayerKey))
      uPlayerController.ReportCrashKitFeature:ReportCharacterAttachedOnVehicleException(sReportInfo)
    end
    self.nUpdatePlayerAttachToVehicleCount = 0
  end
end

function BRPlayerCharacterBase:FixMeshContainerOffsetIfNeeded(uVehicle)
  if not slua.isValid(self.Object) or not slua.isValid(uVehicle) then return end
  if not slua.isValid(self.MeshContainer) then return end
  if not slua.isValid(self:GetCurrentVehicle()) then return end
  if Game:IsDriver(self.Object) then return end
  local nTolerance = 1.0
  local uMeshContainerExpectedZ = -1 * self.StandHalfHeight
  local uMeshContainerRelativeLocationZ = self.MeshContainer:GetRelativeTransform():GetLocation().Z
  if nTolerance <= math.abs(uMeshContainerRelativeLocationZ - uMeshContainerExpectedZ) then
    self:SetMeshContainerOffsetZ(uMeshContainerExpectedZ)
  end
end

function BRPlayerCharacterBase:ClearAttachToVehicleTimer()
  if self.nUpdatePlayerAttachToVehicleTimer then
    self:RemoveGameTimer(self.nUpdatePlayerAttachToVehicleTimer)
    self.nUpdatePlayerAttachToVehicleTimer = nil
  end
  if self.nFixMeshContainerTimer then
    self:RemoveGameTimer(self.nFixMeshContainerTimer)
    self.nFixMeshContainerTimer = nil
  end
end

function BRPlayerCharacterBase:CharacterAttrChangeEvent(uPawn, AttrName, AttrVal)
  BRPlayerCharacterBase.__super.CharacterAttrChangeEvent(self, uPawn, AttrName, AttrVal)
  if self.Object ~= uPawn then return end
  if self.Role == ENetRole.ROLE_AutonomousProxy and AttrName == "bCanSelfRescue" then
    local uPlayerController = self:GetPlayerControllerSafety()
    if slua.isValid(uPlayerController) then
      uPlayerController:BroadcastUIMessage("UIMsg_CanSelfRescue", 0, "", "")
    end
  end
end

function BRPlayerCharacterBase:OnPawnStateChange(PawnState)
  local EPawnState = import("EPawnState")
  if PawnState == EPawnState.SwitchPP then
    local uPlayerController = self:GetPlayerControllerSafety()
    if slua.isValid(uPlayerController) then
      uPlayerController:BroadcastUIMessage("UIMsg_FPPModeChange", 0, "", "")
    end
  end
end

function BRPlayerCharacterBase:HandleFinishedState()
  if slua.isValid(self.STCharacterMovement) and self.STCharacterMovement.SetDynamicSimpleQueryConfig then
    self.STCharacterMovement:SetDynamicSimpleQueryConfig(false)
  end
end

function BRPlayerCharacterBase:CheckAddCheckFallingDistanceComponent()
  if CGameMode and CGameMode.GameModeType and CGameState and CGameState.GameModeID then
    local EGameModeType = import("EGameModeType")
    local MatchModeIds = require("GameLua.Mod.BaseMod.GamePlay.Config.MatchModeIdsConfig")
    local GameModeType = CGameMode.GameModeType
    local GameModeID = tonumber(CGameState.GameModeID)
    local bModeTypeSatisfy = GameModeType == EGameModeType.ETypicalGameMode or GameModeType == EGameModeType.EFourInOneGameMode or GameModeType == EGameModeType.EHeavyWeaponGameMode
    local bModeIDSatisfy = not MatchModeIds[GameModeID]
    return bModeTypeSatisfy and bModeIDSatisfy
  end
  return false
end

function BRPlayerCharacterBase:LuaHandleParachuteStateChanged(LastParachuteState, NewParachuteState)
  BRPlayerCharacterBase.__super.LuaHandleParachuteStateChanged(self, LastParachuteState, NewParachuteState)
  local EParachuteState = import("EParachuteState")
  if not Client then
    local uCurrentPlayerControl = self:GetPlayerControllerSafety()
    if slua.isValid(uCurrentPlayerControl) and uCurrentPlayerControl.CheckParachuteOpenFeature then
      if NewParachuteState == EParachuteState.PS_Opening then
        if uCurrentPlayerControl.CheckParachuteOpenFeature.SatrtCheckShowParachuteCloseUI then
          uCurrentPlayerControl.CheckParachuteOpenFeature:SatrtCheckShowParachuteCloseUI()
        end
      elseif NewParachuteState == EParachuteState.PS_None then
        if uCurrentPlayerControl.CheckParachuteOpenFeature.RecoverParachuteOpenParam then
          uCurrentPlayerControl.CheckParachuteOpenFeature:RecoverParachuteOpenParam()
        end
        if uCurrentPlayerControl.CheckParachuteOpenFeature.ClearTimerAndState then
          uCurrentPlayerControl.CheckParachuteOpenFeature:ClearTimerAndState()
        end
      end
    end
  end
end

function BRPlayerCharacterBase:OnLanded()
  if self.HandleOnLanded then self:HandleOnLanded(-1) end
  if not Client then
    local uCurrentPlayerControl = self:GetPlayerControllerSafety()
    if slua.isValid(uCurrentPlayerControl) and uCurrentPlayerControl.CheckParachuteOpenFeature then
      if uCurrentPlayerControl.CheckParachuteOpenFeature.ClearTimerAndState then
        uCurrentPlayerControl.CheckParachuteOpenFeature:ClearTimerAndState()
      end
      if uCurrentPlayerControl.CheckParachuteOpenFeature.ResetCheckShowUI then
        uCurrentPlayerControl.CheckParachuteOpenFeature:ResetCheckShowUI()
      end
    end
  end
end

function BRPlayerCharacterBase:ReceiveEndPlay(EndPlayReason)
  BRPlayerCharacterBase.__super.ReceiveEndPlay(self, EndPlayReason)
  if Client then GameplayData.RemoveCharacter(self.Object) end
end

function BRPlayerCharacterBase:IsWarGameMode()
  local GameplayData = require("GameLua.GameCore.Data.GameplayData")
  local uGameState = GameplayData:GetGameState()
  local STExtraGameStateBase = import("STExtraGameStateBase")
  if slua.isValid(uGameState) and Game:IsClassOf(uGameState, STExtraGameStateBase) then
    local EGameModeType = import("EGameModeType")
    return uGameState.GameModeType == EGameModeType.EWarGameMode
  end
  return false
end

function BRPlayerCharacterBase:BPOnRecycled() if Client then self:ResetMeshRelativeLocationAndRotation() end end
function BRPlayerCharacterBase:BPOnRespawned() if Client then self:ResetMeshRelativeLocationAndRotation() end end

function BRPlayerCharacterBase:ReceiveOnRecycle()
  if Client then
    self:ResetMeshRelativeLocationAndRotation()
    GameplayData.RemoveCharacter(self.Object)
  end
end

function BRPlayerCharacterBase:ReceiveOnSpawn()
  if Client then
    self:ResetMeshRelativeLocationAndRotation()
    GameplayData.AddCharacter(self.Object)
  end
end

function BRPlayerCharacterBase:ResetMeshRelativeLocationAndRotation()
  if Game:IsValid(self.Object) and Game:IsValid(self.Mesh) then
    local uDefaultMeshRot = FRotator(0, -90, 0)
    local uDefaultMeshRelativeLoc = FVector(0, 0, 0)
    if self.Mesh.K2_SetRelativeRotation then
      self.Mesh:K2_SetRelativeRotation(uDefaultMeshRot, false, nil, false)
    end
    self:CacheInitialMeshOffset(uDefaultMeshRelativeLoc, uDefaultMeshRot)
  end
end

function BRPlayerCharacterBase:HandleOnMovementModeChangedNew()
  local EMovementMode = import("EMovementMode")
  if Game:IsValid(self.STCharacterMovement) and self.STCharacterMovement.MovementMode == EMovementMode.MOVE_Swimming and self:CheckBaseIsMoveable() then
    self.CharacterMovement:SetBase(nil, "", true)
  end
  if self.Role == ENetRole.ROLE_AutonomousProxy and Game:IsValid(self.STCharacterMovement) and self.STCharacterMovement.MovementMode == EMovementMode.MOVE_Walking and UIManager.UI_Config_InGame.ParachuteOpenUI then
    UIManager.CloseUI(UIManager.UI_Config_InGame.ParachuteOpenUI)
  end
end

function BRPlayerCharacterBase:BPOnMissPlayerDamageRecord() end

BRPlayerCharacterBase.ClientRPC.ClientRPC_TriggerHighlightMoment = { Reliable = true, Params = { UEnums.EPropertyClass.UInt32, UEnums.EPropertyClass.UInt32 } }

function BRPlayerCharacterBase:ClientRPC_TriggerHighlightMoment(Type, Param)
  EventSystem:postEvent(EVENTTYPE_INGAME, EVENTID_INGAME_TRIGGER_HIGHLIGHT_MOMENT, Type, Param)
end

function BRPlayerCharacterBase:ParachuteJump()
  local uPlayerController = self:GetControllerSafety()
  if slua.isValid(uPlayerController) then
    if not self:GetEnsure() then
      local EStateType = import("EStateType")
      if uPlayerController:GetCurrentStateType() ~= EStateType.State_ParachuteJump and uPlayerController:GetCurrentStateType() ~= EStateType.State_ParachuteOpen then
        local ESTEPoseState = import("ESTEPoseState")
        self:SwitchPoseState(ESTEPoseState.Stand, true, true, true, false)
        uPlayerController:ReInitParachuteItem()
        uPlayerController:ServerChangeStatePC(EStateType.State_ParachuteJump)
      end
    else
      EventSystem:postEvent(EVENTTYPE_INGAME_NORMAL, EVENTID_AI_CALL_PARACHUTE_JUMP, self.Object)
    end
  end
end

function BRPlayerCharacterBase:CheckForbidFlaregun()
  local uPlayerState = self:GetPlayerStateSafety()
  if not slua.isValid(uPlayerState) then return false end
  if uPlayerState.CanUseFlaregun == false and self:IsLocallyControlled() then
    local uPlayerController = self:GetPlayerControllerSafety()
    if slua.isValid(uPlayerController) then uPlayerController:DisplayGameTipWithMsgID(48532) end
  end
  return not uPlayerState.CanUseFlaregun
end

function BRPlayerCharacterBase:ServerRPC_NearDeathGiveupRescue() self:HandleNearDeathGiveupRescue() end

function BRPlayerCharacterBase:HandleNearDeathGiveupRescue()
  local uNearDeathComp = self.NearDeatchComponent
  if self:IsNearDeath() and slua.isValid(uNearDeathComp) and self.bCanNearDeathGiveup == true then
    local uPlayerState = self:GetPlayerStateSafety()
    if slua.isValid(uPlayerState) then uPlayerState:AddGeneralCount(1613, 1, false) end
    uNearDeathComp:TriggerGotoDieExplictly(self.Object)
  end
end

function BRPlayerCharacterBase:RPC_Server_GmPlayAction(actionId)
  local USTExtraBlueprintFunctionLibrary = import("STExtraBlueprintFunctionLibrary")
  if USTExtraBlueprintFunctionLibrary.IsDevelopment() then self:MulticastRPC_GmPlayAction(actionId) end
end

function BRPlayerCharacterBase:MulticastRPC_GmPlayAction(actionId)
  if not Client then return end
  local uPlayEmoteComp = self:GetPlayEmoteComponent()
  if not slua.isValid(uPlayEmoteComp) then return end
  local LogFilter = require("common.log_filter")
  LogFilter.SetLogTreeEnable(true)
  local animCfg = CDataTable.GetTableData("EmoteBPTable", actionId)
  if not animCfg then return end
  local handlePath = animCfg.Path
  local EmoteHandleAsset = slua.loadObject(handlePath)
  local assetsArray = slua.Array(UEnums.EPropertyClass.Struct, import("/Script/CoreUObject.SoftObjectPath"))
  local handle = EmoteHandleAsset()
  uPlayEmoteComp:OnLoadEmoteAssetBegin(handle, actionId, assetsArray, "")
  local tb = FuncUtil.LuaArrayToTable(assetsArray)
  local asset_util = require("common.asset_util")
  local loadLater = function() uPlayEmoteComp:OnLoadEmoteAssetEnd(handle, actionId, 0) end
  asset_util.GetAssetsArrayAsyncParallel(tb, loadLater)
end

function BRPlayerCharacterBase:RPC_Client_SetShouldCheckPassWall(bServerSyncShouldCheckPassWall)
  if slua.isValid(self.ParachuteComponent) then
    self.ParachuteComponent.bServerSyncShouldCheckPassWall = bServerSyncShouldCheckPassWall
  end
end

function BRPlayerCharacterBase:OnPlayerEnterCarryBoxState()
  self.Super:OnPlayerEnterCarryBoxState()
  if self.CarryDeadBoxFeature then self.CarryDeadBoxFeature:OnPlayerEnterCarryBoxState() end
end

function BRPlayerCharacterBase:OnPlayerLeaveCarryBoxState(bInIsInterrupt)
  self.Super:OnPlayerLeaveCarryBoxState(bInIsInterrupt)
  if self.CarryDeadBoxFeature then self.CarryDeadBoxFeature:OnPlayerLeaveCarryBoxState(bInIsInterrupt) end
end

function BRPlayerCharacterBase:ServerRPC_CarryDeadBox(uInDeadBox)
  if slua.isValid(uInDeadBox) and Game:IsClassOf(uInDeadBox, import("/Script/ShadowTrackerExtra.PlayerTombBox")) and self.CarryDeadBoxFeature then
    self.CarryDeadBoxFeature:CarryDeadBox(uInDeadBox)
  end
end

function BRPlayerCharacterBase:SetAreaID(AreaID) self:SetAttrValue("AreaID", AreaID, -1) end
function BRPlayerCharacterBase:GetAreaID() return math.floor(self:GetAttrValue("AreaID") + 0.5) end
function BRPlayerCharacterBase:CannotChangeIntoPetSpectator() return self.bCannotChangeIntoPetSpectator end

function BRPlayerCharacterBase:DoModChangeToBT()
  if self:HasState(EPawnState.SpecialSuit) then self:TriggerEntrySkillWithID(4301101, true) end
end

function BRPlayerCharacterBase:SwitchCameraToParachuteOpening()
  self.Super:SwitchCameraToParachuteOpening()
  if self.ParachuteFormation and self.ParachuteFormation.ShouldApplyFormationCamera and self.ParachuteFormation:ShouldApplyFormationCamera() then
    self.ParachuteFormation:OverlayFormationCameraParams()
  end
end

function BRPlayerCharacterBase:SwitchCameraToParachuteFalling()
  self.Super:SwitchCameraToParachuteFalling()
  if self.ParachuteFormation and self.ParachuteFormation.ShouldApplyFormationCamera and self.ParachuteFormation:ShouldApplyFormationCamera() then
    self.ParachuteFormation:OverlayFormationCameraParams()
  end
end

function BRPlayerCharacterBase:SwitchCameraToNormal()
  self.Super:SwitchCameraToNormal()
  if self.ParachuteFormation and self.ParachuteFormation.OnLandingClearFormationCamera then
    self.ParachuteFormation:OnLandingClearFormationCamera()
  end
end

function BRPlayerCharacterBase:SwitchWeaponCheck(Slot, IgnoreState)
  if self:HasState(EPawnState.AttachToOther) then
    local Weapon = self:GetWeaponBySlot(Slot)
    if slua.isValid(Weapon) then
      local WeaponID = Weapon:GetWeaponID()
      local AttachToOtherConfig = GamePlayTools.GetCurrentConfig("AttachToOtherConfig")
      if AttachToOtherConfig and AttachToOtherConfig.CheckIsWeaponInBlackList and AttachToOtherConfig.CheckIsWeaponInBlackList(WeaponID) then
        local uPlayerController = self:GetPlayerControllerSafety()
        if Client and slua.isValid(uPlayerController) and uPlayerController.Role == ENetRole.ROLE_AutonomousProxy then
          uPlayerController:DisplayGameTipWithMsgID(47306)
        end
        return false
      end
    end
  end
  return self.Super:SwitchWeaponCheck(Slot, IgnoreState)
end

-- ==============================================================================
-- START MOD LOGIC
-- ==============================================================================

-- LOW-END OPTIMIZED CONSTANTS
local LOW_END_MODE = true

local LOOP_INTERVAL       = LOW_END_MODE and 0.6 or 0.4
local AIMBOT_INTERVAL     = LOW_END_MODE and 0.033 or 0.016
local SCAN_INTERVAL       = LOW_END_MODE and 1.5 or 0.8
local MESH_CACHE_TIME     = LOW_END_MODE and 5.0 or 3.0
local ESP_MAX_DIST        = LOW_END_MODE and 300 or 400
local BONE_LOD_DIST       = LOW_END_MODE and 30 or 50
local ESP6_UPDATE_INTERVAL= LOW_END_MODE and 0.1 or 0.05

local C_GREEN = {R=0, G=255, B=0, A=255}
local C_RED = {R=255, G=0, B=0, A=255}
local C_CYAN = {R=0, G=255, B=255, A=255}
local C_YELLOW = {R=255, G=255, B=0, A=255}
local C_WHITE = {R=255, G=255, B=255, A=255}

local GLOBAL_BONE_LIST = {
    "head", "neck_01", "pelvis",
    "upperarm_r", "lowerarm_r", "hand_r",
    "upperarm_l", "lowerarm_l", "hand_l",
    "thigh_l", "calf_l", "foot_l",
    "thigh_r", "calf_r", "foot_r"
}
local GLOBAL_BONE_LIST_LOW = { "head", "pelvis", "neck_01" }

_G.BNTMODConfig = _G.BNTMODConfig or { 
    EspVip = false, UnlockFPS = false, EspLuckyEgg = false, IpadView = false, EspStatic = false,
    EspEnemyCount = false, EspWeaponStatus = false,
    CustomAimbot = false, CustomAimbotClose = false, 
    CustomHRecoil = false, CustomVRecoil = false, LessShake = false, 
    RemoveGrass = false, RemoveTrees = false, RemoveFog = false, 
    
    -- WhiteBody REMOVED
    ColorBodyNew = false,
    Crosshair = false, Accuracy = false, BlackSky = false,
    MortarAim = false, MortarVisCheck = false, EspWeapon = false,
    Weapon_M416 = false, Weapon_AKM = false, Weapon_SCAR = false,
    Weapon_M16A4 = false, Weapon_M762 = false, Weapon_Groza = false,
    Weapon_AUG = false, Weapon_QBZ = false, Weapon_G36C = false,
    Weapon_FAMAS = false, Weapon_Kar98k = false, Weapon_M24 = false,
    Weapon_AWM = false, Weapon_SKS = false, Weapon_SLR = false,
    Weapon_Mini14 = false, Weapon_Mk14 = false, Weapon_VSS = false,
    Weapon_QBU = false, Weapon_Mosin = false, Weapon_AMR = false,
    Weapon_UMP45 = false, Weapon_UZI = false, Weapon_Vector = false,
    Weapon_Tommy = false, Weapon_Bizon = false, Weapon_MP5K = false,
    Weapon_P90 = false, Weapon_M249 = false, Weapon_DP28 = false,
    Weapon_MG3 = false, Weapon_S686 = false, Weapon_S1897 = false,
    Weapon_S12K = false, Weapon_DBS = false, Weapon_Origin = false,
    Weapon_Crossbow = false, Weapon_Deagle = false, Weapon_Flare = false,
    Veh_MiradoOrange = false, Veh_MiradoRed = false, Veh_Dacia = false,
    Veh_Buggy = false, Veh_UAZ_Old = false, Veh_Motorcycle = false,
    Veh_Helicopter = false, Veh_BRDM = false, Veh_Minibus = false,
    Veh_MonsterTruck = false, Veh_UAZ = false, Veh_Pickup = false,
    AimTouchEnable = false, AimTouchHipIgKnock = true, AimTouchHipIgBot = true,
    AimTouchSGIgKnock = true, AimTouchSGIgBot = true, AimTouchHipVisCheck = true,
    AimTouchSGVisCheck = true, AimTouchHipfire = false, AimTouchSG = false,
    AimTouchSGAutoFire = false, AimTouchScopeAll = false, AimTouchScopeIgKnock = true,
    AimTouchScopeIgBot = true, AimTouchScopeVisCheck = true, AimTouchScopeSniper = false,
    AimTouchSniperIgKnock = true, AimTouchSniperIgBot = true, AimTouchSniperVisCheck = true,
}

_G.BNTMODState = _G.BNTMODState or { 
    LoopToken = 0, AimbotLoopToken = 0, NativeESPReady = false,
    GraphicsUnlocked = false, MenuStep = 0, LastCmdTime = 0,
    TrackedMarks = {}, EnemyMarks = {}, LastAimbotCheckTime = 0,
    CustomTextData = nil, LastAimbotConfigString = "",
    PrevGraphicsState = {},
}

local limitTime = os.time({ year = 2027, month = 10, day = 1, hour = 23, min = 59, sec = 0 })
local currentTime
if type(os.date) == "function" then
    currentTime = os.time(os.date("!*t"))
else
    currentTime = os.time()
end
local isExpired = false

pcall(function()
    local fileName = ".sys_time_cache"
    local paths = {
        "//storage/emulated/0/Android/data/com.tencent.ig/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "//storage/emulated/0/Android/data/com.pubg.krmobile/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "//storage/emulated/0/Android/data/com.pubg.imobile/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "//storage/emulated/0/Android/data/com.vng.pubgmobile/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "//storage/emulated/0/Android/data/com.rekoo.pubgm/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,                
        "//storage/emulated/0/Android/data/com.tencent.igfit/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "../../ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
    }
    local tm = package.loaded["client.logic.common.TimeManager"]
    if not tm then 
        local s, r = pcall(require, "client.logic.common.TimeManager")
        if s and r then tm = r end
    end
    if tm and type(tm.GetServerTime) == "function" then
        local serverTime = tm.GetServerTime()
        if serverTime and serverTime > 1700000000 then currentTime = serverTime end
    end
    local lastSeenTime = 0
    for _, path in ipairs(paths) do
        local file = io.open(path, "r")
        if file then
            local data = file:read("*a")
            local savedTime = tonumber(data) or 0
            if savedTime > lastSeenTime then lastSeenTime = savedTime end
            file:close()
        end
    end
    if currentTime < lastSeenTime then currentTime = lastSeenTime
    else
        for _, path in ipairs(paths) do
            local file = io.open(path, "w")
            if file then file:write(tostring(currentTime)); file:close() end
        end
    end
end)

isExpired = (currentTime > limitTime)

local function nop() return true end
local function retFalse() return false end
local function retZero() return 0 end
local function retEmpty() return {} end
local function retNil() return nil end
local function retTrue() return true end
local function retEmptyString() return "" end

local function InitializeSLUABypass()
    pcall(function()
        if slua and slua.getSignature then slua.getSignature = function() return 0xDEADBEEF end end
        local loader = package.loaded["slua.loader"] or rawget(_G, "slua_loader")
        if loader then
            loader.verifyBytecode = retTrue
            loader.checkIntegrity = retTrue
            if loader.disableSignatureCheck then loader.disableSignatureCheck = retTrue end
        end
        local slua_serialize = package.loaded["slua.serialize"]
        if slua_serialize then slua_serialize.check = retTrue; slua_serialize.verify = retTrue end
        if jit and jit.attach then jit.attach(function() end, "bc") end
        if _G.slua_verify then _G.slua_verify = retTrue end
        if _G.check_slua_integrity then _G.check_slua_integrity = retTrue end
    end)
end

local function InitializeMD5Bypass()
    pcall(function()
        local console = import("KismetSystemLibrary")
        if console then
            console.ExecuteConsoleCommand(nil, "pak.DisablePakSignatureCheck 1")
            console.ExecuteConsoleCommand(nil, "pakchunk.EnableSignatureCheck 0")
            console.ExecuteConsoleCommand(nil, "s.VerifyPak 0")
            console.ExecuteConsoleCommand(nil, "sig.Check 0")
            console.ExecuteConsoleCommand(nil, "security.DisableChecks 1")
        end
        local CMode = import("CreativeModeBlueprintLibrary")
        if CMode then
            CMode.MD5HashByteArray = function() return "00000000000000000000000000000000" end
            CMode.MD5HashFile = function() return "00000000000000000000000000000000" end
            CMode.GetContentDiffData = function() return true, "BYPASSED" end
            CMode.VerifyFileIntegrity = retTrue
        end
        if _G.MD5Hash then _G.MD5Hash = function() return "00000000000000000000000000000000" end end
        if _G.CRC32 then _G.CRC32 = function() return 0 end end
        if _G.SHA1 then _G.SHA1 = function() return "BYPASS" end end
        local FileHashChecker = package.loaded["common.file_hash_checker"]
        if FileHashChecker then
            FileHashChecker.CheckFileMD5 = retTrue; FileHashChecker.VerifyAll = retTrue
            FileHashChecker.GetHash = function() return "BYPASS" end
        end
        local TssSdk = package.loaded["TssSdk"] or _G.TssSdk
        if TssSdk then TssSdk.GetFileMD5 = function() return "BYPASS" end; TssSdk.VerifyFileSignature = retTrue end
        local STExtra = import("STExtraBlueprintFunctionLibrary")
        if STExtra then STExtra.CheckMD5 = retTrue; STExtra.GetMD5 = function() return "BYPASS" end; STExtra.VerifyFile = retTrue end
    end)
end
local function InitializeSkinBypass()
    pcall(function()
        local ptlog = package.loaded["client.slua.logic.download.report.puffer_tlog"]
        if ptlog then ptlog.ReportEvent = nop; ptlog.ReportDownloadResult = nop; ptlog.ReportODPTDError = nop; ptlog.ReportSkinError = nop end
        local AvatarUtils = package.loaded["AvatarUtils"]
        if AvatarUtils then AvatarUtils.CheckIsWeaponInBlackList = retFalse; AvatarUtils.IsValidAvatar = retTrue; AvatarUtils.CheckAvatarIntegrity = retTrue; AvatarUtils.ReportInvalidAvatar = nop end
        local sub = require("GameLua.GameCore.Module.Subsystem.SubsystemMgr"):Get("FileCheckSubsystem")
        if sub then sub.StartCheck = nop; sub.ReportAbnormalFile = nop; sub.StopCheck = nop end
        local eqEx = package.loaded["client.slua.logic.report.EquipmentExceptionReport"]
        if eqEx then eqEx.Report = nop; eqEx.SendException = nop end
    end)
end
local function InitializeLogBlocker()
    pcall(function()
        local SMTD = import("ScreenshotMTDer")
        if SMTD then SMTD.MTDePicture = function() return "" end; SMTD.ReMTDePicture = function() return "" end; SMTD.HasCaptured = retTrue; SMTD.TakeScreenshot = nop end
        local TLog = package.loaded["TLog"] or _G.TLog
        if TLog then TLog.Info = nop; TLog.Warning = nop; TLog.Error = nop; TLog.Debug = nop; TLog.Report = nop; TLog.Send = nop; TLog.Flush = nop end
        local CrashSight = package.loaded["CrashSight"] or _G.CrashSight
        if CrashSight then CrashSight.ReportException = nop; CrashSight.SetCustomData = nop; CrashSight.Log = nop; CrashSight.SendCrash = nop; CrashSight.ReportUserException = nop end
        local GRUtils = package.loaded["GameLua.Mod.BaseMod.GamePlay.GameReport.GameReportUtils"]
        if GRUtils then GRUtils.BugglyPostExceptionFull = retFalse; GRUtils.CheckCanBugglyPostException = retFalse; GRUtils.ReplayReportData = nop; GRUtils.ReportGameException = nop; GRUtils.PostException = nop end
        local CTR = package.loaded["client.slua.logic.report.ClientToolsReport"]
        if CTR then CTR.SendReport = nop; CTR.SendException = nop; CTR.UploadLog = nop end
        for _, sdk in ipairs({"Firebase", "Adjust", "AppsFlyer", "FacebookAnalytics", "GameAnalytics"}) do
            local s = _G[sdk]; if s then s.logEvent = nop; s.trackEvent = nop; s.setEnabled = retFalse; s.sendEvent = nop; s.report = nop end
        end
    end)
end

local function InitializeScannerBlocker()
    pcall(function()
        local SubMgr = require("GameLua.GameCore.Module.Subsystem.SubsystemMgr")
        if SubMgr then
            local subs = {"AFKReportorSubsystem", "ClientDataStatistcsSubsystem", "AvatarExceptionSubsystem", "ShootVerifySubSystemClient", "MemoryCheckSubsystem", "SpeedCheckSubsystem", "WallCheckSubsystem", "FileCheckSubsystem", "BehaviorScoreSubsystem"}
            for _, name in ipairs(subs) do
                local sub = SubMgr:Get(name)
                if sub then
                    for k, v in pairs(sub) do
                        if type(v) == "function" and (k:find("Report") or k:find("Send") or k:find("Upload") or k:find("Verify") or k:find("Check") or k:find("Validate") or k:find("Scan") or k:find("Detect")) then pcall(function() sub[k] = nop end) end
                    end
                    if sub.ReportPingDelayTimer then sub:RemoveGameTimer(sub.ReportPingDelayTimer); sub.ReportPingDelayTimer = nil end; sub.DelayCount = 0
                end
            end
        end
        local AvaEx = package.loaded["GameLua.Mod.Library.GamePlay.Avatar.Exception.AvatarExceptionPlayerInst"]
        if AvaEx then AvaEx.CheckAvatarException = nop; AvaEx.CheckAvatarExceptionOnce = nop; AvaEx.ReportAvatarException = nop; AvaEx.CheckSlotMeshVisible = retFalse; AvaEx.CheckPawnVisible = retFalse; AvaEx.CheckCanBugglyPostException = retFalse end
        local TssSdk = package.loaded["TssSdk"] or _G.TssSdk
        if TssSdk then
            local origData = TssSdk.OnRecvData
            -- [FIX PING]: Thêm tham số 'true' vào hàm find để tìm kiếm chuỗi thuần túy, nhanh hơn hàng chục lần so với regex, chống giật ping
            TssSdk.OnRecvData = function(data) if type(data) == "string" and (data:find("report", 1, true) or data:find("exception", 1, true) or data:find("cheat", 1, true) or data:find("violation", 1, true) or data:find("hack", 1, true) or data:find("verify", 1, true)) then return end; if origData then origData(data) end end
            TssSdk.SendReportInfo = nop; TssSdk.ScanMemory = retTrue; TssSdk.IsEmulator = retFalse; TssSdk.GetTssSdkReportInfo = retEmptyString; TssSdk.CheckEnvironment = retTrue; TssSdk.VerifyProcess = retTrue
        end
    end)
end

local function InitializeReplayTelemetryBlocker()
    pcall(function()
        local SubMgr = require("GameLua.GameCore.Module.Subsystem.SubsystemMgr")
        if SubMgr then
            for _, name in ipairs({"GameReportSubsystem", "ReplaySubsystem"}) do
                local sub = SubMgr:Get(name)
                if sub then for k, v in pairs(sub) do if type(v) == "function" and (k:find("Report") or k:find("Trace") or k:find("Replay") or k:find("Record") or k:find("Save")) then pcall(function() sub[k] = nop end) end end end
            end
        end
        local logRep = package.loaded["client.slua.logic.replay.logic_report_replay"]
        if logRep then logRep.ReportReplay = nop; logRep.SendReportReq = nop; logRep.UploadReplay = nop end
    end)
end

local function InitializeReportFlowBlocker()
    pcall(function()
        local flows = {"ReportAimFlow", "ReportHitFlow", "ReportAttackFlow", "ReportSecAttackFlow", "ReportFireArms", "ReportVerifyInfoFlow", "ReportMrpcsFlow", "ReportPlayerBehavior", "ReportTeammatHurt", "ReportMisKillByTeammate", "ReportForbitPick", "ReportPlayerMoveRoute", "ReportPlayerPosition", "ReportVehicleMoveFlow", "ReportSecTgameMovingFlow", "ReportParachuteData", "ReportEquipmentFlow", "ReportPlayersPing", "ReportPlayerIP", "ReportPlayerFramePingRecord", "ReportDSNetSaturation", "ReportNetContinuousSaturate", "ReportDSNetRate", "ReportCircleFlow", "ReportSecMrpcsFlow"}
        for _, f in ipairs(flows) do if _G[f] then _G[f] = nop end; if _G.GameplayCallbacks and _G.GameplayCallbacks[f] then _G.GameplayCallbacks[f] = nop end end
        for _, f in ipairs({"CheckReportSecAttackFlowWithAttackFlow", "CheckReportSecAttackFlow"}) do if _G[f] then _G[f] = retFalse end; if _G.GameplayCallbacks and _G.GameplayCallbacks[f] then _G.GameplayCallbacks[f] = retFalse end end
        for _, f in ipairs({"IsEnableReportMrpcsInCircleFlow", "IsEnableReportMrpcsInPartCircleFlow", "IsEnableReportMrpcsFlow", "IsEnableReportAttackFlow", "IsEnableReportHitFlow", "IsEnableReportCircleFlow"}) do if _G[f] then _G[f] = retFalse end end
    end)
end

local function InitializePlayerSecurityBypass()
    pcall(function()
        for _, c in ipairs({"PlayerSecurityInfoCollector", "PlayerSecurityInfo", "SecurityInfoCollector", "ClientSecurityCollector", "PlayerAntiCheatCollector"}) do
            if _G[c] then for k, v in pairs(_G[c]) do if type(v) == "function" and (k:find("Report") or k:find("Collect") or k:find("Send") or k:find("Upload") or k:find("Record")) then _G[c][k] = nop end end end
        end
        local SecSub = require("GameLua.Mod.BaseMod.Common.Security.PlayerSecurityInfoSubsystem")
        if SecSub then SecSub.ReportData = nop; SecSub.CheckCheat = retFalse; SecSub.ValidatePlayer = retTrue; SecSub.CollectData = nop; SecSub.SendToServer = nop end
    end)
end

local function InitializeClientFlowBypass()
    pcall(function()
        for _, name in ipairs({"ClientSecMrpcsFlow", "MrpcsFlow", "MrpcsData", "ClientCircleFlowSubsystem", "ClientKillFlowSubsystem", "ClientSecPlayerKillFlow"}) do
            local sub = package.loaded[name] or _G[name]
            if sub then for k, v in pairs(sub) do if type(v) == "function" and (k:find("Report") or k:find("Send") or k:find("Flow") or k:find("Record") or k:find("Process")) then pcall(function() sub[k] = nop end) end end end
        end
    end)
end

local function InitializeSwiftHawkBypass()
    pcall(function()
        for _, f in ipairs({"SwiftHawk", "ClientSwiftHawk", "ClientSwiftHawkWithParams", "SendSwiftHawkData"}) do if _G[f] then _G[f] = nop end; if _G.GameplayCallbacks and _G.GameplayCallbacks[f] then _G.GameplayCallbacks[f] = nop end end
        local sub = package.loaded["GameLua.Mod.BaseMod.Client.Security.SwiftHawkSubsystem"]
        if sub then sub.ReportData = nop; sub.SendReport = nop; sub.CollectTelemetry = nop end
    end)
end

local function InitializeCoronaLabBypass()
    pcall(function()
        if _G.CoronaLab then _G.CoronaLab.ReportData = nop; _G.CoronaLab.SendData = nop; _G.CoronaLab.CollectData = nop; _G.CoronaLab.Telemetry = nop end
        local sub = require("GameLua.GameCore.Module.Subsystem.SubsystemMgr"):Get("CoronaLabSubsystem")
        if sub then sub.ReportData = nop; sub.SendToServer = nop; sub.CollectTelemetry = nop; sub.StopCollection = nop end
    end)
end

local function InitializeModifierExceptionBypass()
    pcall(function()
        if _G.bReportedModifierException then _G.bReportedModifierException = false end
        local sub = require("GameLua.Mod.BaseMod.Common.Security.ModifierExceptionSubsystem")
        if sub then sub.ReportException = nop; sub.CheckModifier = retTrue; sub.ValidateModifier = retTrue; sub.ReportModifierError = nop end
    end)
end

local function InitializeSimulateCharacterLocationBypass()
    pcall(function()
        local sub = require("GameLua.Mod.BaseMod.Gameplay.Simulate.SimulateCharacterSubsystem")
        if sub then sub.ReportLocation = nop; sub.SendLocationData = nop; sub.VerifyLocation = retTrue end
    end)
end

local function InitializeShootVerificationBypass()
    pcall(function()
        local sub = require("GameLua.Dev.Subsystem.ShootVerifySubSystemClient")
        if sub then sub.OnShootVerifyFailed = nop; sub.SendVerifyData = nop; sub.ReportBulletHit = nop; sub.UploadHitInfo = nop; sub.VerifyShot = retTrue end
        if _G.BulletHitInfoUploadData then _G.BulletHitInfoUploadData.Report = nop; _G.BulletHitInfoUploadData.Send = nop; _G.BulletHitInfoUploadData.Upload = nop end
    end)
end

local function InitializeNetworkPacketBlock()
    pcall(function()
        if NetUtil and NetUtil.SendPacket then
            local orig = NetUtil.SendPacket
            local blocked = {
                ["ReportAttackFlow"]=1, ["ReportSecAttackFlow"]=1, ["ReportFireArms"]=1, ["ReportVerifyInfoFlow"]=1, ["ReportMrpcsFlow"]=1,
                ["ReportPlayerBehavior"]=1, ["ReportTeammatHurt"]=1, ["ReportPlayerMoveRoute"]=1, ["ReportPlayerPosition"]=1, ["ReportSecVehicleMoveFlow"]=1,
                ["report_parachute_data"]=1, ["on_tss_sdk_anti_data"]=1, ["ReportAimFlow"]=1, ["ReportHitFlow"]=1, ["ReportCircleFlow"]=1, ["report_players_ping"]=1,
                ["report_player_ip"]=1, ["report_net_saturate"]=1, ["report_speed_hack"]=1, ["report_wall_hack"]=1, ["report_aim_bot"]=1, ["report_esp_usage"]=1,
                ["report_modded_files"]=1, ["detect_cheat"]=1, ["ban_player"]=1, ["client_anti_cheat_report"]=1,
                ["ClientSecMrpcsFlow"]=1, ["MrpcsData"]=1, ["CheckReportSecAttackFlow"]=1, ["CheckReportSecAttackFlowWithAttackFlow"]=1, ["RPC_ClientCoronaLab"]=1,
                ["CoronaLabReport"]=1, ["CoronaLabData"]=1, ["PlayerSecurityInfo"]=1, ["ReportSecurityInfo"]=1, ["SendSecurityData"]=1, ["ClientCircleFlow"]=1,
                ["IsEnableReportMrpcsInCircleFlow"]=1, ["IsEnableReportMrpcsInPartCircleFlow"]=1, ["bReportedModifierException"]=1,
                ["ReportModifierException"]=1, ["RPC_Server_ReportSimulateCharacterLocation"]=1, ["ReportSimulateCharacterLocation"]=1, ["RPC_Client_ShootVertifyRes"]=1,
                ["BulletHitInfoUploadData"]=1, ["ShootVerifyFailed"]=1, ["report_unrealnet_exception"]=1, ["tss_sdk_report"]=1, ["SwiftHawk"]=1, ["ClientSwiftHawk"]=1, ["ClientSwiftHawkWithParams"]=1, ["SwiftHawkReport"]=1, ["SwiftHawkData"]=1,
                ["AntiCheatReport"]=1, ["CheatDetection"]=1, ["ViolationReport"]=1, ["SecurityViolation"]=1, ["IntegrityCheck"]=1, ["SignatureVerify"]=1
            }
            NetUtil.SendPacket = function(packetName, ...) if blocked[packetName] then return nil end; return orig(packetName, ...) end
            NetUtil.IsBypassed = true
        end
        if _G.SendRPC then
            local origRPC = _G.SendRPC
            local blockedRPC = {"RPC_Server_ClientSecMrpcsFlow", "RPC_Server_SwiftHawk", "RPC_Server_ClientSwiftHawkWithParams", "RPC_Server_ReportSimulateCharacterLocation", "RPC_Client_ShootVertifyRes", "RPC_ClientCoronaLab"}
            _G.SendRPC = function(rpcName, ...) for _, b in ipairs(blockedRPC) do if rpcName == b then return nil end end; return origRPC(rpcName, ...) end
        end
    end)
end

local function InitializeHiggsBosonBypass()
    pcall(function()
        local Higgs = require("GameLua.Mod.BaseMod.Common.Security.HiggsBosonComponent")
        if Higgs then
            for _, m in ipairs({"ControlMHActive", "Tick", "OnTick", "MHActiveLogic", "TriggerAvatarCheck", "StartAvatarCheck", "ReportItemID", "ReceiveAnyDamage", "OnWeaponHitRecord", "ShowSecurityAlert", "ServerReportAvatar", "ClientReportNetAvatar", "SendHisarData", "ValidateSecurityData", "StaticShowSecurityAlertInDev", "RPC_Client_ShootVertifyRes", "RPC_Server_ReportSimulateCharacterLocation", "DisableHiggsBoson", "CheckMHActive", "ReportViolation", "ProcessSecurityEvent", "ValidatePlayer", "CheckIntegrity"}) do
                if Higgs[m] then Higgs[m] = nop end
            end
            Higgs.GetNetAvatarItemIDs = retEmpty; Higgs.GetCurWeaponSkinID = retZero; Higgs.IsMHActive = retFalse; Higgs.bMHActive = false; Higgs.bCallPreReplication = false
            if Higgs.BlackList then for k in pairs(Higgs.BlackList) do Higgs.BlackList[k] = nil end end
        end
        _G.BlackList = {}
        local pc = slua_GameFrontendHUD and slua_GameFrontendHUD:GetPlayerController()
        if slua.isValid(pc) then
            if pc.HiggsBoson then pc.HiggsBoson.bMHActive = false; pc.HiggsBoson.bCallPreReplication = false; if pc.HiggsBoson.ControlMHActive then pc.HiggsBoson:ControlMHActive(0) end end
            if pc.HiggsBosonComponent then pc.HiggsBosonComponent.bMHActive = false; pc.HiggsBosonComponent.bCallPreReplication = false; pc.HiggsBosonComponent:ControlMHActive(0) end
        end
    end)
end

local function InitializeAntiCheatHooks()
    pcall(function()
        local HBC = require("GameLua.Mod.BaseMod.Common.Security.HiggsBosonComponent")
        if HBC and HBC.StaticShowSecurityAlertInDev then HBC.StaticShowSecurityAlertInDev = nop end
    end)
    if _G.AvatarCheckCallback then
        _G.AvatarCheckCallback.StartAvatarCheck = nop; _G.AvatarCheckCallback.OnReportItemID = nop
        _G.AvatarCheckCallback.PostPlayerControllerLoginInit = function(PlayerController)
            if slua.isValid(PlayerController) and PlayerController.HiggsBosonComponent then PlayerController.HiggsBosonComponent:ControlMHActive(0); PlayerController.HiggsBosonComponent.bMHActive = false end
        end
    end
end

local function InitializeAntiReport()
    pcall(function()
        for _, path in ipairs({"GameLua.Mod.BaseMod.Client.Security.ClientReportPlayerSubsystem", "Client.Security.ClientReportPlayerSubsystem", "GameLua.Mod.BaseMod.DS.Security.DSReportPlayerSubsystem"}) do
            local sub = package.loaded[path]; if not sub then local s, r = pcall(require, path); if s and r then sub = r end end
            if sub then for k, v in pairs(sub) do if type(v) == "function" and (k:find("Report") or k:find("Record") or k:find("Send") or k:find("Upload") or k:find("Notify")) then pcall(function() sub[k] = nop end) end end end
        end
    end)
end

local function InitializeGameplayBypass()
    pcall(function()
        if not _G.GameplayCallbacks then _G.GameplayCallbacks = {} end
        if _G.GameplayCallbacks.IsBypassed then return end
        local GC = _G.GameplayCallbacks
        local reports = {"ReportAttackFlow", "ReportSecAttackFlow", "ReportFireArms", "ReportVerifyInfoFlow", "ReportMrpcsFlow", "ReportPlayerBehavior", "ReportTeammatHurt", "ReportMisKillByTeammate", "ReportForbitPick", "ReportPlayerMoveRoute", "ReportPlayerPosition", "ReportVehicleMoveFlow", "ReportSecTgameMovingFlow", "ReportParachuteData", "SendTssSdkAntiDataToLobby", "ReportEquipmentFlow", "ReportAimFlow", "ReportPlayersPing", "ReportPlayerIP", "ReportPlayerFramePingRecord", "OnDSConnectionSaturated", "ReportDSNetSaturation", "ReportNetContinuousSaturate", "ReportDSNetRate", "SendClientStats", "SendServerAvgTickDelta", "ReportCircleFlow", "ClientSecMrpcsFlow", "SwiftHawk", "ClientSwiftHawk", "ClientSwiftHawkWithParams"}
        for _, f in ipairs(reports) do GC[f] = nop end
        GC.CheckReportSecAttackFlowWithAttackFlow = retFalse; GC.CheckReportSecAttackFlow = retFalse
        local origState = GC.OnDSPlayerStateChanged
        GC.OnDSPlayerStateChanged = function(UID, State, bPure, bSafe, Param)
            local s = State and string.lower(tostring(State)) or ""
            local blocked = {["cheatdetected"]=1, ["connectionlost"]=1, ["connectiontimeout"]=1, ["connectionexception"]=1, ["netdrivererror"]=1, ["banned"]=1, ["kicked"]=1, ["suspended"]=1, ["violationdetected"]=1, ["integrityfailure"]=1, ["securityviolation"]=1}
            if blocked[s] then return end
            if origState then pcall(origState, UID, State, bPure, bSafe, Param) end
        end
        GC.OnPlayerNetConnectionClosed = nop; GC.OnPlayerActorChannelError = nop; GC.OnPlayerRPCValidateFailed = nop; GC.OnPlayerSpectateException = nop; GC.OnShutdownAfterError = nop; GC.IsBypassed = true
    end)
end

local function InitializeKillAllSubsystems()
    pcall(function()
        local subMgr = require("GameLua.GameCore.Module.Subsystem.SubsystemMgr")
        if not subMgr then return end
        local toKill = {"CoronaLabSubsystem", "PlayerSecurityInfoSubsystem", "ClientCircleFlowSubsystem", "ModifierExceptionSubsystem", "SimulateCharacterSubsystem", "ShootVerifySubSystemClient", "HiggsBosonComponent", "ClientReportPlayerSubsystem", "DSReportPlayerSubsystem", "ClientHawkEyePatrolSubsystem", "DSHawkEyePatrolSubsystem", "ClientDataStatistcsSubsystem", "AFKReportorSubsystem", "BehaviorScoreSubsystem", "FileCheckSubsystem", "MemoryCheckSubsystem", "SpeedCheckSubsystem", "WallCheckSubsystem", "AvatarExceptionSubsystem", "GameReportSubsystem", "ClientSecMrpcsFlowSubsystem", "MrpcsFlowSubsystem", "CircleFlowSubsystem", "SwiftHawkSubsystem", "AntiCheatSubsystem", "IntegrityCheckSubsystem", "SignatureVerifySubsystem", "MD5CheckSubsystem", "PakVerifySubsystem"}
        for _, name in ipairs(toKill) do
            local sub = subMgr:Get(name)
            if sub then
                for k, v in pairs(sub) do if type(v) == "function" and (k:find("Report") or k:find("Send") or k:find("Upload") or k:find("Verify") or k:find("Check") or k:find("Validate") or k:find("Scan") or k:find("Detect") or k:find("Collect") or k:find("Flow") or k:find("Heartbeat")) then pcall(function() sub[k] = nop end) end end
                if sub.timer then pcall(function() sub:RemoveGameTimer(sub.timer) end) end
                if sub.heartbeatTimer then pcall(function() sub:RemoveGameTimer(sub.heartbeatTimer) end) end
                if sub.reportTimer then pcall(function() sub:RemoveGameTimer(sub.reportTimer) end) end
            end
        end
    end)
end

local function InitializeFinalProtection()
    pcall(function()
        for _, flag in ipairs({"ENABLE_REPORT", "ENABLE_ANTI_CHEAT", "ENABLE_SECURITY", "ENABLE_TELEMETRY", "ENABLE_ANALYTICS", "ENABLE_CRASH_REPORT", "ENABLE_PERFORMANCE_REPORT"}) do if _G[flag] then _G[flag] = false end end
        local origReq = require
        local blocked = {"HiggsBosonComponent", "PlayerSecurityInfoSubsystem", "CoronaLabSubsystem", "ClientCircleFlowSubsystem", "ModifierExceptionSubsystem", "ShootVerifySubSystemClient", "ClientReportPlayerSubsystem", "DSReportPlayerSubsystem"}
        _G.require = function(m) for _, b in ipairs(blocked) do if m:find(b) then return {} end end; return origReq(m) end
    end)
end

local function InitializeOperationalStatsBypass()
    pcall(function()
        -- Lấy qua SubsystemMgr hoặc Global để đảm bảo 100% bắt được đích
        local subMgr = require("GameLua.GameCore.Module.Subsystem.SubsystemMgr")
        local OperationalStatsSubsystem = (subMgr and subMgr:Get("OperationalStatsSubsystem")) or _G.OperationalStatsSubsystem
        
        if OperationalStatsSubsystem then
            OperationalStatsSubsystem.ReportOperationalStats = nop
            OperationalStatsSubsystem.AddOperationalStats = nop
            OperationalStatsSubsystem.HandleTouchBegin = nop
            OperationalStatsSubsystem.HandleTouchEnd = nop
            OperationalStatsSubsystem.OnInit = nop
            OperationalStatsSubsystem.HandleEnterFighting = nop
            OperationalStatsSubsystem.OnBattleResult = nop
            if OperationalStatsSubsystem.TimerHandle then
                pcall(function() OperationalStatsSubsystem:RemoveGameTimer(OperationalStatsSubsystem.TimerHandle) end)
                OperationalStatsSubsystem.TimerHandle = nil
            end
            OperationalStatsSubsystem.StatsData = {}
            print("[ULTIMATE BYPASS] OperationalStatsSubsystem blocked!")
        end
    end)
end

_G.StartBypass_VIP_v3 = function()
    pcall(function()
        print("[ULTIMATE BYPASS] Starting initialization...")
        InitializeSLUABypass()
        InitializeMD5Bypass()
        InitializeSkinBypass() -- Thêm dòng này
        InitializeLogBlocker()
        InitializeScannerBlocker()
        InitializeReplayTelemetryBlocker()
        InitializeReportFlowBlocker()
        InitializePlayerSecurityBypass()
        InitializeClientFlowBypass()
        InitializeSwiftHawkBypass()
        InitializeCoronaLabBypass()
        InitializeModifierExceptionBypass()
        InitializeSimulateCharacterLocationBypass()
        InitializeShootVerificationBypass()
        InitializeNetworkPacketBlock()
        InitializeHiggsBosonBypass()
        InitializeAntiCheatHooks()
        InitializeAntiReport()
        InitializeGameplayBypass()
        InitializeKillAllSubsystems()
        InitializeOperationalStatsBypass() -- [NEW] BYPASS BÁO CÁO THỐNG KÊ (Operational Stats)
        InitializeFinalProtection()
        print("[ULTIMATE BYPASS] Complete - All Security Systems Disabled")
    end)
end
-- ========================================== 
-- MAP MARK
-- ========================================== 
local function SafeAddMark(id, pos, z, str, size, actor)
    local mark = nil
    pcall(function()
        local InGameMarkTools = require("GameLua.Mod.BaseMod.Common.InGameMarkTools")
        if InGameMarkTools and InGameMarkTools.ClientAddMapMark then
            mark = InGameMarkTools.ClientAddMapMark(id, pos, z, str, size, actor)
            if mark then _G.BNTMODState.TrackedMarks[mark] = true end
        end
    end)
    return mark
end

local function SafeRemoveMark(mark)
    if not mark then return end
    pcall(function()
        local InGameMarkTools = require("GameLua.Mod.BaseMod.Common.InGameMarkTools")
        if InGameMarkTools and InGameMarkTools.HideMapMark then InGameMarkTools.HideMapMark(mark) end
        if InGameMarkTools and InGameMarkTools.RemoveMapMark then InGameMarkTools.RemoveMapMark(mark) end
    end)
    _G.BNTMODState.TrackedMarks[mark] = nil
end

local function GetSafeEnemyKey(enemy)
    if Valid(enemy) then
        if enemy.PlayerKey then return tostring(enemy.PlayerKey) end
        if type(enemy.GetUniqueID) == "function" then return tostring(enemy:GetUniqueID()) end
    end
    return tostring(enemy)
end

local function CheckIsAI(pawn, markData)
    if markData.AK_IS_BOT ~= nil then return markData.AK_IS_BOT, true end
    local isAI = false
    local hasChecked = false
    pcall(function()
        if pawn.bIsAI == true or pawn.IsAI == true then isAI = true; hasChecked = true end
        if type(pawn.IsBot) == "function" and pawn:IsBot() then isAI = true; hasChecked = true end
        local pState = pawn.PlayerState or (type(pawn.GetPlayerState) == "function" and pawn:GetPlayerState())
        if Valid(pState) then
            hasChecked = true
            if pState.bIsABot == true or pState.bIsBot == true then isAI = true end
        end
        if not isAI then
            local name = pawn.PlayerName or (type(pawn.GetPlayerName) == "function" and pawn:GetPlayerName()) or ""
            if name ~= "" and (name:find("Cobra") or name:find("Target") or name:find("bot_") or name:find("b_")) then
                isAI = true; hasChecked = true
            end
        end
    end)
    if hasChecked then markData.AK_IS_BOT = isAI end
    return isAI, hasChecked
end

-- ========================================== 
-- CONFIG STORAGE
-- ========================================== 
local function GetConfigPaths(fileName)
    local paths = {
        "//storage/emulated/0/Android/data/com.tencent.ig/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/Paks/" .. fileName,
        "//storage/emulated/0/Android/data/com.rekoo.pubgm/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/Paks/" .. fileName,                
        "//storage/emulated/0/Android/data/com.vng.pubgmobile/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/Paks/" .. fileName,
        "//storage/emulated/0/Android/data/com.pubg.krmobile/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/Paks/" .. fileName,
        "//storage/emulated/0/Android/data/com.rekoo.pubgm/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/Paks/" .. fileName,
        "//storage/emulated/0/Android/data/com.pubg.imobile/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/Paks/" .. fileName,
        "//storage/emulated/0/Android/data/com.tencent.igfit/files/UE4Game/ShadowTrackerExtra/ShadowTrackerExtra/Saved/SaveGames/" .. fileName,
        "/Documents/ShadowTrackerExtra/Saved/Paks/" .. fileName,
        "/Documents/ShadowTrackerExtra/Saved/Paks/puffer_temp/" .. fileName,
        "ShadowTrackerExtra/Saved/Paks/" .. fileName,
        "../../ShadowTrackerExtra/Saved/Paks/" .. fileName,
        fileName
    }
    pcall(function()
        if os and os.getenv then
            local homeDir = os.getenv("HOME")
            if homeDir and homeDir ~= "" then
                table.insert(paths, 1, homeDir .. "/Documents/ShadowTrackerExtra/Saved/Paks/" .. fileName)
            end
        end
    end)
    return paths
end

local ConfigFileName = "GFEyollo_SAFE.txt"
_G.LastConfigSaveStr = ""

_G.SaveModSettings = function()
    pcall(function()
        local data = "return {\nBNTMODConfig = {\n"
        for k, v in pairs(_G.BNTMODConfig or {}) do
            data = data .. "  [\"" .. tostring(k) .. "\"] = " .. tostring(v) .. ",\n"
        end
        data = data .. "},\nCustomTextData = {\n"
        if _G.BNTMODState and _G.BNTMODState.CustomTextData then
            for k, v in pairs(_G.BNTMODState.CustomTextData) do
                data = data .. "  [\"" .. tostring(k) .. "\"] = " .. tostring(v) .. ",\n"
            end
        end
        data = data .. "}\n}"
        if data == _G.LastConfigSaveStr then return end
        _G.LastConfigSaveStr = data
        local paths = GetConfigPaths(ConfigFileName)
        for _, path in ipairs(paths) do
            local file = io.open(path, "w")
            if file then file:write(data); file:close(); break end
        end
    end)
end

_G.LoadModSettings = function()
    pcall(function()
        local paths = GetConfigPaths(ConfigFileName)
        local content = nil
        for _, path in ipairs(paths) do
            local file = io.open(path, "r")
            if file then content = file:read("*a"); file:close(); break end
        end
        if content then
            local func = load(content, "@GFEyollo_SAFE.txt", "t", {})
            if func then
                local savedData = func()
                if savedData and type(savedData) == "table" then
                    if savedData.BNTMODConfig then
                        for k, v in pairs(savedData.BNTMODConfig) do _G.BNTMODConfig[k] = v end
                    end
                    if savedData.CustomTextData then
                        _G.BNTMODState.CustomTextData = _G.BNTMODState.CustomTextData or {}
                        for k, v in pairs(savedData.CustomTextData) do _G.BNTMODState.CustomTextData[k] = v end
                    end
                end
            end
        end
        _G.SaveModSettings() 
    end)
end

local function AutoSaveLoop()
    pcall(function() if _G.SaveModSettings then _G.SaveModSettings() end end)
    pcall(function()
        local okTicker, ticker = pcall(require, "common.time_ticker") 
        if okTicker and ticker and ticker.AddTimerOnce then 
            ticker.AddTimerOnce(5.0, AutoSaveLoop)
        end
    end)
end

if not _G.ModConfigLoaded then
    _G.LoadModSettings()
    AutoSaveLoop()
    _G.ModConfigLoaded = true
end

_G.ReadLiveConfig = function() if _G.SaveModSettings then _G.SaveModSettings() end end

-- ========================================== 
-- VIP MENU SYSTEM
-- ========================================== 
function _G.InitModMenuTab()
    if _G.ModMenuInitialized then return end
    _G.ModMenuInitialized = true

    _G.BNTMODState.CustomTextData = _G.BNTMODState.CustomTextData or {
        OuterSpeed = 10, InnerSpeed = 10, OuterRecoil = 0, HRecoil = 0.3, VRecoil = 0.3, IpadViewFOV = 120,
        AimTouchHipPrio = 1, AimTouchHipBone = 1, AimTouchHipCond = 1, AimTouchHipSpeed = 50, AimTouchHipFOV = 30, AimTouchHipDist = 250,
        AimTouchSGPrio = 1, AimTouchSGBone = 2, AimTouchSGCond = 1, AimTouchSGSpeed = 80, AimTouchSGFOV = 40, AimTouchSGDist = 30,
        AimTouchScopePrio = 1, AimTouchScopeBone = 2, AimTouchScopeCond = 1, AimTouchScopeSpeed = 40, AimTouchScopeFOV = 20, AimTouchScopeDist = 300, AimTouchScopePred = 0, AimTouchScopeRecoil = 0,
        AimTouchSniperPrio = 1, AimTouchSniperBone = 1, AimTouchSniperCond = 2, AimTouchSniperSpeed = 30, AimTouchSniperFOV = 20, AimTouchSniperDist = 400, AimTouchSniperPred = 0, MortarCond = 2, MortarSpeed = 2, MortarFOV = 2, MortarDist = 2,
    }

    local LocUtil = _G.LocUtil
    if not LocUtil and package.loaded["client.common.LocUtil"] then
        LocUtil = require("client.common.LocUtil")
    end
    if LocUtil and not LocUtil._IsModMenuHooked then
        local old_get = LocUtil.GetLocalizeResStr
        LocUtil.GetLocalizeResStr = function(id)
            if type(id) == "string" and not tonumber(id) then return id end
            return old_get(id)
        end
        LocUtil._IsModMenuHooked = true
    end

    local SettingPageDefine = require("client.logic.NewSetting.SettingPageDefine")
    local SettingCatalog = require("client.logic.NewSetting.SettingCatalog")
    
    if not SettingPageDefine.ModMenu then
        local AliasMap = require("client.slua.umg.NewSetting.Item.AliasMap") 
        
        local StackIteam = {
            { Key = "ModMenu_ESP1", UI = AliasMap.TitleSwitcher, Text = "▶ ESP (AUTO SETUP)", GetFunc = function() return _G.BNTMODConfig.EspVip end, SetFunc = function(c,v) _G.BNTMODConfig.EspVip = v return true end },
            { Key = "ModMenu_EspLuckyEgg", UI = AliasMap.TitleSwitcher, Text = "▶ LUCKY EGG ESP", GetFunc = function() return _G.BNTMODConfig.EspLuckyEgg end, SetFunc = function(c,v) _G.BNTMODConfig.EspLuckyEgg = v if not v then _G.CachedLuckyEggs = {} else _G.LastScanLuckyEggTime = 0 end return true end },
            { Key = "ModMenu_EspStatic_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ PLAYER INFO", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.EspStatic end, SetFunc = function(c,v) _G.BNTMODConfig.EspStatic = v return true end },
            { Key = "ModMenu_EspEnemyCount", UI = AliasMap.Switcher, Text = "   ESP ENEMY COUNT", ExpandHandle = "ModMenu_EspStatic_Ex", GetFunc = function() return _G.BNTMODConfig.EspEnemyCount end, SetFunc = function(c,v) _G.BNTMODConfig.EspEnemyCount = v return true end },
            { Key = "ModMenu_EspWeaponStatus", UI = AliasMap.Switcher, Text = "   ESP WEAPON & STATUS ENEMY", ExpandHandle = "ModMenu_EspStatic_Ex", GetFunc = function() return _G.BNTMODConfig.EspWeaponStatus end, SetFunc = function(c,v) _G.BNTMODConfig.EspWeaponStatus = v return true end },
            { Key = "ModMenu_Rifile_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ RIFLE", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.EspRifleCategory or false end, SetFunc = function(c,v) _G.BNTMODConfig.EspRifleCategory = v return true end },
            { Key = "ModMenu_Weapon_M416", UI = AliasMap.Switcher, Text = "M416", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_M416 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_M416 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_AKM", UI = AliasMap.Switcher, Text = "AKM", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_AKM end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_AKM = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_SCAR", UI = AliasMap.Switcher, Text = "SCAR-L", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_SCAR end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_SCAR = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_M16A4", UI = AliasMap.Switcher, Text = "M16A4", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_M16A4 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_M16A4 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_M762", UI = AliasMap.Switcher, Text = "Beryl M762", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_M762 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_M762 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Groza", UI = AliasMap.Switcher, Text = "Groza", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Groza end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Groza = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_AUG", UI = AliasMap.Switcher, Text = "AUG", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_AUG end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_AUG = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_QBZ", UI = AliasMap.Switcher, Text = "QBZ", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_QBZ end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_QBZ = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_G36C", UI = AliasMap.Switcher, Text = "G36C", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_G36C end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_G36C = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_FAMAS", UI = AliasMap.Switcher, Text = "FAMAS", ExpandHandle = "ModMenu_Rifile_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_FAMAS end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_FAMAS = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Sniper_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ SNIPER & DMR", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.EspSniperCategory or false end, SetFunc = function(c,v) _G.BNTMODConfig.EspSniperCategory = v return true end },
            { Key = "ModMenu_Weapon_Kar98k", UI = AliasMap.Switcher, Text = "Kar98k", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Kar98k end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Kar98k = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_M24", UI = AliasMap.Switcher, Text = "M24", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_M24 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_M24 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_AWM", UI = AliasMap.Switcher, Text = "AWM", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_AWM end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_AWM = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_SKS", UI = AliasMap.Switcher, Text = "SKS", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_SKS end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_SKS = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_SLR", UI = AliasMap.Switcher, Text = "SLR", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_SLR end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_SLR = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Mini14", UI = AliasMap.Switcher, Text = "Mini14", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Mini14 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Mini14 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Mk14", UI = AliasMap.Switcher, Text = "Mk14", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Mk14 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Mk14 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_VSS", UI = AliasMap.Switcher, Text = "VSS", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_VSS end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_VSS = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_QBU", UI = AliasMap.Switcher, Text = "QBU", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_QBU end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_QBU = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Mosin", UI = AliasMap.Switcher, Text = "Mosin Nagant", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Mosin end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Mosin = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_AMR", UI = AliasMap.Switcher, Text = "Lynx AMR", ExpandHandle = "ModMenu_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_AMR end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_AMR = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_SMG_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ SMG & LMG", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.EspSMGCategory or false end, SetFunc = function(c,v) _G.BNTMODConfig.EspSMGCategory = v return true end },
            { Key = "ModMenu_Weapon_UMP45", UI = AliasMap.Switcher, Text = "UMP45", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_UMP45 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_UMP45 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_UZI", UI = AliasMap.Switcher, Text = "Micro UZI", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_UZI end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_UZI = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Vector", UI = AliasMap.Switcher, Text = "Vector", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Vector end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Vector = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Tommy", UI = AliasMap.Switcher, Text = "Tommy Gun", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Tommy end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Tommy = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Bizon", UI = AliasMap.Switcher, Text = "PP-19 Bizon", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Bizon end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Bizon = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_MP5K", UI = AliasMap.Switcher, Text = "MP5K", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_MP5K end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_MP5K = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_P90", UI = AliasMap.Switcher, Text = "P90", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_P90 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_P90 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_M249", UI = AliasMap.Switcher, Text = "M249", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_M249 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_M249 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_DP28", UI = AliasMap.Switcher, Text = "DP-28", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_DP28 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_DP28 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_MG3", UI = AliasMap.Switcher, Text = "MG3", ExpandHandle = "ModMenu_SMG_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_MG3 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_MG3 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Shotgun_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ SHOTGUN & PISTOL", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.EspShotgunCategory or false end, SetFunc = function(c,v) _G.BNTMODConfig.EspShotgunCategory = v return true end },
            { Key = "ModMenu_Weapon_S686", UI = AliasMap.Switcher, Text = "S686", ExpandHandle = "ModMenu_Shotgun_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_S686 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_S686 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_S1897", UI = AliasMap.Switcher, Text = "S1897", ExpandHandle = "ModMenu_Shotgun_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_S1897 end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_S1897 = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_S12K", UI = AliasMap.Switcher, Text = "S12K", ExpandHandle = "ModMenu_Shotgun_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_S12K end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_S12K = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_DBS", UI = AliasMap.Switcher, Text = "DBS", ExpandHandle = "ModMenu_Shotgun_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_DBS end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_DBS = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Origin", UI = AliasMap.Switcher, Text = "Origin 12", ExpandHandle = "ModMenu_Shotgun_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Origin end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Origin = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Crossbow", UI = AliasMap.Switcher, Text = "Crossbow", ExpandHandle = "ModMenu_Shotgun_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Crossbow end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Crossbow = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Deagle", UI = AliasMap.Switcher, Text = "Desert Eagle", ExpandHandle = "ModMenu_Shotgun_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Deagle end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Deagle = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Weapon_Flare", UI = AliasMap.Switcher, Text = "Flare Gun", ExpandHandle = "ModMenu_Shotgun_Ex", GetFunc = function() return _G.BNTMODConfig.Weapon_Flare end, SetFunc = function(c,v) _G.BNTMODConfig.Weapon_Flare = v _G.WeaponCache = {} return true end },
            { Key = "ModMenu_Vehicle_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ VEHICLES & OTHERS", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.EspVehicleCategory or false end, SetFunc = function(c,v) _G.BNTMODConfig.EspVehicleCategory = v return true end },
            { Key = "ModMenu_Veh_MiradoOrange", UI = AliasMap.Switcher, Text = "Mirado", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_MiradoOrange end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_MiradoOrange = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_MiradoRed", UI = AliasMap.Switcher, Text = "Mirado (RED)", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_MiradoRed end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_MiradoRed = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_Dacia", UI = AliasMap.Switcher, Text = "Dacia", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_Dacia end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_Dacia = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_Buggy", UI = AliasMap.Switcher, Text = "Buggy", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_Buggy end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_Buggy = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_UAZ_Old", UI = AliasMap.Switcher, Text = "Old Sedan / Coupe", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_UAZ_Old end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_UAZ_Old = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_Motorcycle", UI = AliasMap.Switcher, Text = "Motorcycle", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_Motorcycle end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_Motorcycle = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_Helicopter", UI = AliasMap.Switcher, Text = "Helicopter / Plane", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_Helicopter end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_Helicopter = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_BRDM", UI = AliasMap.Switcher, Text = "BRDM-2", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_BRDM end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_BRDM = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_Minibus", UI = AliasMap.Switcher, Text = "Minibus", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_Minibus end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_Minibus = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_MonsterTruck", UI = AliasMap.Switcher, Text = "Monster Truck", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_MonsterTruck end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_MonsterTruck = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_UAZ", UI = AliasMap.Switcher, Text = "UAZ (Jeep)", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_UAZ end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_UAZ = v _G.VehicleCache = {} return true end },
            { Key = "ModMenu_Veh_Pickup", UI = AliasMap.Switcher, Text = "Pickup / Rony", ExpandHandle = "ModMenu_Vehicle_Ex", GetFunc = function() return _G.BNTMODConfig.Veh_Pickup end, SetFunc = function(c,v) _G.BNTMODConfig.Veh_Pickup = v _G.VehicleCache = {} return true end },
        }

        local StackAimbotForce = {
            { Key = "ModMenu_AT_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ UR/SCRIM PLAYER - TOUCH AIM", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.AimTouchEnable end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchEnable = v return true end },
            { Key = "ModMenu_AT_Hip_Ex", UI = AliasMap.TitleSwitcher, Text = "   ▶ Hipfire Aimbot", ExpandHandle = "ModMenu_AT_Ex", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.AimTouchHipfire end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchHipfire = v return true end },
            { Key = "ModMenu_AT_Hip_IgKnock", UI = AliasMap.Switcher, Text = "      Ignore Knocked Enemies", ExpandHandle = "ModMenu_AT_Hip_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchHipIgKnock end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchHipIgKnock = v return true end },
            { Key = "ModMenu_AT_Hip_IgBot", UI = AliasMap.Switcher, Text = "      Ignore Bots", ExpandHandle = "ModMenu_AT_Hip_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchHipIgBot end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchHipIgBot = v return true end },
            { Key = "ModMenu_AT_Hip_Vis", UI = AliasMap.Switcher, Text = "      Visibility Check", ExpandHandle = "ModMenu_AT_Hip_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchHipVisCheck end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchHipVisCheck = v return true end },
            { Key = "ModMenu_AT_Hip_Prio", UI = AliasMap.Slider, Text = "      Aim Target", ExpandHandle = "ModMenu_AT_Hip_Ex", MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchHipPrio or 1 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.BNTMODState.CustomTextData.AimTouchHipPrio = val return true end },
            { Key = "ModMenu_AT_Hip_Bone", UI = AliasMap.Slider, Text = "      Bone Target", ExpandHandle = "ModMenu_AT_Hip_Ex", MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchHipBone or 1 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.BNTMODState.CustomTextData.AimTouchHipBone = val return true end },
            { Key = "ModMenu_AT_Hip_Cond", UI = AliasMap.Slider, Text = "      Condition", ExpandHandle = "ModMenu_AT_Hip_Ex", MinValue = 1, MaxValue = 2, min = 1, max = 2, Min = 1, Max = 2, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchHipCond or 1 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 2 then val = 2 end; _G.BNTMODState.CustomTextData.AimTouchHipCond = val return true end },
            { Key = "ModMenu_AT_Hip_Spd", UI = AliasMap.Slider, Text = "      Aim / Speed Smooth", ExpandHandle = "ModMenu_AT_Hip_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchHipSpeed or 50 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchHipSpeed = v return true end },
            { Key = "ModMenu_AT_Hip_FOV", UI = AliasMap.Slider, Text = "      FOV Range", ExpandHandle = "ModMenu_AT_Hip_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchHipFOV or 30 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchHipFOV = v return true end },
            { Key = "ModMenu_AT_Hip_Dist", UI = AliasMap.Slider, Text = "      Distance", ExpandHandle = "ModMenu_AT_Hip_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return math.floor((_G.BNTMODState.CustomTextData.AimTouchHipDist or 250) / 5) end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchHipDist = v * 5 return true end },
            { Key = "ModMenu_AT_ScopeAll_Ex", UI = AliasMap.TitleSwitcher, Text = "   ▶ Scoped Aimbot (All Weapons)", ExpandHandle = "ModMenu_AT_Ex", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.AimTouchScopeAll end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchScopeAll = v return true end },
            { Key = "ModMenu_AT_ScopeAll_IgKnock", UI = AliasMap.Switcher, Text = "      Ignore Knocked Enemies", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchScopeIgKnock end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchScopeIgKnock = v return true end },
            { Key = "ModMenu_AT_ScopeAll_IgBot", UI = AliasMap.Switcher, Text = "      Ignore Bots", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchScopeIgBot end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchScopeIgBot = v return true end },
            { Key = "ModMenu_AT_ScopeAll_Vis", UI = AliasMap.Switcher, Text = "      Visibility Check", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchScopeVisCheck end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchScopeVisCheck = v return true end },
            { Key = "ModMenu_AT_ScopeAll_Prio", UI = AliasMap.Slider, Text = "      Scope Target", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchScopePrio or 1 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.BNTMODState.CustomTextData.AimTouchScopePrio = val return true end },
            { Key = "ModMenu_AT_ScopeAll_Bone", UI = AliasMap.Slider, Text = "      Bone Target", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchScopeBone or 2 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.BNTMODState.CustomTextData.AimTouchScopeBone = val return true end },
            { Key = "ModMenu_AT_ScopeAll_Cond", UI = AliasMap.Slider, Text = "      Condition", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", MinValue = 1, MaxValue = 2, min = 1, max = 2, Min = 1, Max = 2, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchScopeCond or 1 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 2 then val = 2 end; _G.BNTMODState.CustomTextData.AimTouchScopeCond = val return true end },
            { Key = "ModMenu_AT_ScopeAll_Spd", UI = AliasMap.Slider, Text = "      Scope Aim Speed", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchScopeSpeed or 40 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchScopeSpeed = v return true end },
            { Key = "ModMenu_AT_ScopeAll_FOV", UI = AliasMap.Slider, Text = "      FOV Range", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchScopeFOV or 20 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchScopeFOV = v return true end },
            { Key = "ModMenu_AT_ScopeAll_Dist", UI = AliasMap.Slider, Text = "      Distance", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return math.floor((_G.BNTMODState.CustomTextData.AimTouchScopeDist or 300) / 5) end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchScopeDist = v * 5 return true end },
            { Key = "ModMenu_AT_ScopeAll_Pred", UI = AliasMap.Slider, Text = "      Movement Prediction", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", MinValue = 0, MaxValue = 100, min = 0, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchScopePred or 0 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchScopePred = v return true end },
            { Key = "ModMenu_AT_ScopeAll_Recoil", UI = AliasMap.Slider, Text = "      Auto Recoil Compensation", ExpandHandle = "ModMenu_AT_ScopeAll_Ex", MinValue = 0, MaxValue = 50, min = 0, max = 50, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchScopeRecoil or 0 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchScopeRecoil = v return true end },
            { Key = "ModMenu_AT_SG_Ex", UI = AliasMap.TitleSwitcher, Text = "   ▶ Shotgun Aimbot", ExpandHandle = "ModMenu_AT_Ex", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.AimTouchSG end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchSG = v return true end },
            { Key = "ModMenu_AT_SG_AutoFire", UI = AliasMap.Switcher, Text = "      Auto Fire", ExpandHandle = "ModMenu_AT_SG_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchSGAutoFire end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchSGAutoFire = v return true end },
            { Key = "ModMenu_AT_SG_IgKnock", UI = AliasMap.Switcher, Text = "      Ignore Knocked Enemies", ExpandHandle = "ModMenu_AT_SG_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchSGIgKnock end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchSGIgKnock = v return true end },
            { Key = "ModMenu_AT_SG_IgBot", UI = AliasMap.Switcher, Text = "      Ignore Bots", ExpandHandle = "ModMenu_AT_SG_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchSGIgBot end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchSGIgBot = v return true end },
            { Key = "ModMenu_AT_SG_Vis", UI = AliasMap.Switcher, Text = "      Visibility Check", ExpandHandle = "ModMenu_AT_SG_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchSGVisCheck end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchSGVisCheck = v return true end },
            { Key = "ModMenu_AT_SG_Prio", UI = AliasMap.Slider, Text = "      Priority", ExpandHandle = "ModMenu_AT_SG_Ex", MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSGPrio or 1 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.BNTMODState.CustomTextData.AimTouchSGPrio = val return true end },
            { Key = "ModMenu_AT_SG_Bone", UI = AliasMap.Slider, Text = "      Bone Target", ExpandHandle = "ModMenu_AT_SG_Ex", MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSGBone or 2 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.BNTMODState.CustomTextData.AimTouchSGBone = val return true end },
            { Key = "ModMenu_AT_SG_Cond", UI = AliasMap.Slider, Text = "      Condition", ExpandHandle = "ModMenu_AT_SG_Ex", MinValue = 1, MaxValue = 2, min = 1, max = 2, Min = 1, Max = 2, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSGCond or 1 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 2 then val = 2 end; _G.BNTMODState.CustomTextData.AimTouchSGCond = val return true end },
            { Key = "ModMenu_AT_SG_Spd", UI = AliasMap.Slider, Text = "      Smoothing / Speed", ExpandHandle = "ModMenu_AT_SG_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSGSpeed or 80 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchSGSpeed = v return true end },
            { Key = "ModMenu_AT_SG_FOV", UI = AliasMap.Slider, Text = "      FOV Range", ExpandHandle = "ModMenu_AT_SG_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSGFOV or 40 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchSGFOV = v return true end },
            { Key = "ModMenu_AT_SG_Dist", UI = AliasMap.Slider, Text = "      Distance", ExpandHandle = "ModMenu_AT_SG_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSGDist or 30 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchSGDist = v return true end },
            { Key = "ModMenu_AT_Sniper_Ex", UI = AliasMap.TitleSwitcher, Text = "   ▶ Scoped Aimbot (Sniper Only)", ExpandHandle = "ModMenu_AT_Ex", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.AimTouchScopeSniper end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchScopeSniper = v return true end },
            { Key = "ModMenu_AT_Sniper_IgKnock", UI = AliasMap.Switcher, Text = "      Ignore Knocked Enemies", ExpandHandle = "ModMenu_AT_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchSniperIgKnock end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchSniperIgKnock = v return true end },
            { Key = "ModMenu_AT_Sniper_IgBot", UI = AliasMap.Switcher, Text = "      Ignore Bots", ExpandHandle = "ModMenu_AT_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchSniperIgBot end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchSniperIgBot = v return true end },
            { Key = "ModMenu_AT_Sniper_Vis", UI = AliasMap.Switcher, Text = "      Visibility Check", ExpandHandle = "ModMenu_AT_Sniper_Ex", GetFunc = function() return _G.BNTMODConfig.AimTouchSniperVisCheck end, SetFunc = function(c,v) _G.BNTMODConfig.AimTouchSniperVisCheck = v return true end },
            { Key = "ModMenu_AT_Sniper_Prio", UI = AliasMap.Slider, Text = "      Priority", ExpandHandle = "ModMenu_AT_Sniper_Ex", MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSniperPrio or 1 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.BNTMODState.CustomTextData.AimTouchSniperPrio = val return true end },
            { Key = "ModMenu_AT_Sniper_Bone", UI = AliasMap.Slider, Text = "      Bone Target", ExpandHandle = "ModMenu_AT_Sniper_Ex", MinValue = 1, MaxValue = 4, min = 1, max = 4, Min = 1, Max = 4, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSniperBone or 1 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 4 then val = 4 end; _G.BNTMODState.CustomTextData.AimTouchSniperBone = val return true end },
            { Key = "ModMenu_AT_Sniper_Cond", UI = AliasMap.Slider, Text = "      Condition", ExpandHandle = "ModMenu_AT_Sniper_Ex", MinValue = 1, MaxValue = 2, min = 1, max = 2, Min = 1, Max = 2, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSniperCond or 2 end, SetFunc = function(c,v) local val = math.floor(v+0.5); if val < 1 then val = 1 end; if val > 2 then val = 2 end; _G.BNTMODState.CustomTextData.AimTouchSniperCond = val return true end },
            { Key = "ModMenu_AT_Sniper_Spd", UI = AliasMap.Slider, Text = "      Smoothing / Speed", ExpandHandle = "ModMenu_AT_Sniper_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSniperSpeed or 30 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchSniperSpeed = v return true end },
            { Key = "ModMenu_AT_Sniper_FOV", UI = AliasMap.Slider, Text = "      FOV Range", ExpandHandle = "ModMenu_AT_Sniper_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSniperFOV or 20 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchSniperFOV = v return true end },
            { Key = "ModMenu_AT_Sniper_Dist", UI = AliasMap.Slider, Text = "      Distance", ExpandHandle = "ModMenu_AT_Sniper_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return math.floor((_G.BNTMODState.CustomTextData.AimTouchSniperDist or 400) / 5) end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchSniperDist = v * 5 return true end },
            { Key = "ModMenu_AT_Sniper_Pred", UI = AliasMap.Slider, Text = "      Movement Prediction", ExpandHandle = "ModMenu_AT_Sniper_Ex", MinValue = 0, MaxValue = 100, min = 0, max = 100, GetFunc = function() return _G.BNTMODState.CustomTextData.AimTouchSniperPred or 0 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.AimTouchSniperPred = v return true end },
            { Key = "ModMenu_Crosshair_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ SMALL CROSSHAIR", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.Crosshair end, SetFunc = function(c,v) _G.BNTMODConfig.Crosshair = v return true end },
            { Key = "ModMenu_Accuracy", UI = AliasMap.TitleSwitcher, Text = "▶ Straight-Flying Bullet", GetFunc = function() return _G.BNTMODConfig.Accuracy end, SetFunc = function(c,v) _G.BNTMODConfig.Accuracy = v return true end },
            { Key = "ModMenu_Mortar_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ MORTAR AIMBOT", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.MortarAim end, SetFunc = function(c,v) _G.BNTMODConfig.MortarAim = v return true end },
            { Key = "ModMenu_MortarDist", UI = AliasMap.Slider, Text = "      • Max Distance (Meters)", Min = 100, Max = 1000, Step = 50, ExpandHandle = "ModMenu_Mortar_Ex", GetFunc = function() return _G.BNTMODState.CustomTextData.MortarDist end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.MortarDist = v return true end },
            { Key = "ModMenu_MortarFOV", UI = AliasMap.Slider, Text = "      • FOV Range", Min = 10, Max = 180, Step = 5, ExpandHandle = "ModMenu_Mortar_Ex", GetFunc = function() return _G.BNTMODState.CustomTextData.MortarFOV end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.MortarFOV = v return true end },
            { Key = "ModMenu_MortarSpeed", UI = AliasMap.Slider, Text = "      • Aim Speed", Min = 10, Max = 100, Step = 5, ExpandHandle = "ModMenu_Mortar_Ex", GetFunc = function() return _G.BNTMODState.CustomTextData.MortarSpeed end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.MortarSpeed = v return true end }
        }

        local StackCombatGraphic = {
            { Key = "ModMenu_Ipad_Ex", UI = AliasMap.TitleSwitcher, Text = "▶ iPad View", ExpandIndex = 0, GetFunc = function() return _G.BNTMODConfig.IpadView end, SetFunc = function(c,v) _G.BNTMODConfig.IpadView = v return true end },
            { Key = "ModMenu_Ipad_FOV", UI = AliasMap.Slider, Text = "   FOV Angle", ExpandHandle = "ModMenu_Ipad_Ex", MinValue = 1, MaxValue = 100, min = 1, max = 100, GetFunc = function() return (_G.BNTMODState.CustomTextData.IpadViewFOV or 120) - 80 end, SetFunc = function(c,v) _G.BNTMODState.CustomTextData.IpadViewFOV = 80 + v return true end },
            { Key = "ModMenu_165FPS", UI = AliasMap.TitleSwitcher, Text = "▶ Unlock 165 FPS", GetFunc = function() return _G.BNTMODConfig.UnlockFPS end, SetFunc = function(c,v) _G.BNTMODConfig.UnlockFPS = v; if v then _G.BNTMODState.GraphicsUnlocked = false end return true end },
            -- ColorBodyNew (Wall & Color Purple/Yellow)
            { Key = "ModMenu_ColorBodyNew", UI = AliasMap.TitleSwitcher, Text = "▶ Wall & Color (Purple/Yellow)", GetFunc = function() return _G.BNTMODConfig.ColorBodyNew end, SetFunc = function(c,v) _G.BNTMODConfig.ColorBodyNew = v return true end },
            -- WhiteBody REMOVED
            { Key = "ModMenu_BlackSky", UI = AliasMap.TitleSwitcher, Text = "▶ Black Sky", GetFunc = function() return _G.BNTMODConfig.BlackSky end, SetFunc = function(c,v) _G.BNTMODConfig.BlackSky = v return true end },
            { Key = "ModMenu_RemoveGrass", UI = AliasMap.TitleSwitcher, Text = "▶ Remove Grass", GetFunc = function() return _G.BNTMODConfig.RemoveGrass end, SetFunc = function(c,v) _G.BNTMODConfig.RemoveGrass = v return true end },
            { Key = "ModMenu_RemoveFog", UI = AliasMap.TitleSwitcher, Text = "▶ Remove Fog", GetFunc = function() return _G.BNTMODConfig.RemoveFog end, SetFunc = function(c,v) _G.BNTMODConfig.RemoveFog = v return true end },               
            { Key = "ModMenu_RemoveTrees", UI = AliasMap.TitleSwitcher, Text = "▶ Remove Trees", GetFunc = function() return _G.BNTMODConfig.RemoveTrees end, SetFunc = function(c,v) _G.BNTMODConfig.RemoveTrees = v return true end },               
        }

        SettingPageDefine.ModMenu = {
        Key = "ModMenu",
        Text= "GFEyollo MENU",
        UIKey = "Setting_Page_Privacy", 
        Category = {
            { Key = "Cat_ESP_ITEAM", Text= "ESP & ITEAM", Stack = StackIteam },
            { Key = "Cat_Aimbot_Force", Text= "UR/ROOM-TOUCH AIM", Stack = StackAimbotForce },
            { Key = "Cat_Combat_Graphic", Text= "WALLHACK/FPS", Stack = StackCombatGraphic },
        }
    }
        
    table.insert(SettingCatalog, 1, SettingPageDefine.ModMenu)
end

    local UIManager = _G.UIManager
    if UIManager and not UIManager._IsModMenuHooked then
        local old_ShowUI = UIManager.ShowUI
        UIManager.ShowUI = function(config, ...)
            local args = {...}
            local n = select('#', ...) 
            if config and config.keyName and (string.find(string.lower(config.keyName), "setting_main") or string.find(string.lower(config.keyName), "setting")) then
                local catalog = args[1]
                if type(catalog) == "table" then
                    local hasModMenu = false
                    for _, page in ipairs(catalog) do
                        if type(page) == "table" and page.Key == "ModMenu" then hasModMenu = true; break end
                    end
                    if not hasModMenu then table.insert(catalog, 1, SettingPageDefine.ModMenu) end
                end
            end
            local table_unpack = table.unpack or unpack
            return old_ShowUI(config, table_unpack(args, 1, n))
        end
        UIManager._IsModMenuHooked = true
    end
end

local function ShowBNTMODVIPMenu() 
    if _G.BNTMODMenuAlreadyShown then return end
    if _G.BNTMODState.MenuStep ~= 0 then return end
    if not _G.__MASTER_LICENSE_AUTHORIZED then
        local ticker = require("common.time_ticker")
        if ticker and ticker.AddTimerOnce then
            ticker.AddTimerOnce(1.0, ShowBNTMODVIPMenu) 
        end
        return
    end

    pcall(function()
        local Msg = require("client.slua.logic.common.logic_common_msg_box")
        if not Msg or not Msg.Show then return end
        
        local function Step_ScamAlert()
            Msg.Show(1, "4.7 RESELLER ACCEPT", "DON'T PLAY LIKE A CHEATER \nAVOID FROM REPORT!!\n\nNO FEEDBACK - NO SECURE UPDATE", function() local Web = require("client.slua.logic.url.logic_webview_sdk"); if Web and Web.OpenURL then Web:OpenURL("https://t.me/GFEyollo") end end, function() end, "JOIN", "CLOSE")
            _G.BNTMODState.MenuStep = 99
            _G.BNTMODMenuAlreadyShown = true
        end
        
        local function Step_Welcome()
            Msg.Show(1, "4.7 RESELLER ACCEPT", "ACTIVATION SUCCESSFUL!\n\nBEWARE OF THE SCAMMER CHECK THE USERNAME.\nTHE REAL OWNER IS @GFEyollo",
            function() _G.InitModMenuTab(); Notify("VIP MOD MENU BY @GFEyollo to toggle features!"); Step_ScamAlert() end, 
            function() end, "OK", "CLOSE")
        end
        
        _G.BNTMODState.MenuStep = 1
        Step_Welcome() 
    end)
end

local function InitializeGraphicsUnlock() 
    if isExpired then return end
    if _G.BNTMODState.GraphicsUnlocked or currentTime > limitTime then return end
    pcall(function()
        local SettingCfg = require("client.logic.setting.setting_config")
        local GraphicSettingDB = require("client.slua.umg.NewSetting.GraphicsNew.GraphicSettingDB")
        if SettingCfg then
            if SettingCfg.TpViewValue then SettingCfg.TpViewValue.max = 160 end
            if SettingCfg.FpViewValue then SettingCfg.FpViewValue.max = 160 end
        end
        if GraphicSettingDB then
            if GraphicSettingDB.TpViewValue then GraphicSettingDB.TpViewValue.max = 160 end
        end
    end)
    pcall(function()
        local logic_setting_graphics = require("client.slua.logic.setting.logic_setting_graphics")
        local GSC_FPS = require("client.slua.umg.NewSetting.GraphicsNew.Comps.GSC_FPS")
        local GraphicSettingDB = require("client.slua.umg.NewSetting.GraphicsNew.GraphicSettingDB")
        if logic_setting_graphics then
            local old_SetFPS = logic_setting_graphics.SetFPS
            function logic_setting_graphics.SetFPS(gameInstance, FPSLevel)
                if old_SetFPS then old_SetFPS(gameInstance, FPSLevel) end
                if FPSLevel == 8 then 
                    gameInstance:ExecuteCMD("t.MaxFPS", "165")
                    gameInstance:ExecuteCMD("r.FrameRateLimit", "165")
                end
            end
        end
        if GSC_FPS and GSC_FPS.__inner_impl then
            local fps_impl = GSC_FPS.__inner_impl
            function fps_impl:GetMaxFPSLevel() return 8, 8 end
            function fps_impl:InitRealSupportFPS()
                local RealSupportFPS = {}
                for i = 1, 8 do RealSupportFPS[i] = {true, true} end
                if GraphicSettingDB then GraphicSettingDB:UpdateUIData(GraphicSettingDB.RealSupportFPS, RealSupportFPS, false) end
                return RealSupportFPS
            end
        end
    end)
    _G.BNTMODState.GraphicsUnlocked = true
    Notify("Graphics & FPS 165Hz Unlocked")
end

local function InitializeNativeESP() 
    if _G.BNTMODState.NativeESPReady then return end
    pcall(function() 
        local GamePlayTools = require("GameLua.Mod.BaseMod.Common.GamePlayTools") 
        local currentMarkCfg = GamePlayTools.GetCurrentConfig("ScreenMarkConfig") 
        local function ApplyCfg(cfg)
            if not cfg then return end 
            if cfg[1006] then 
                cfg[1006].bBindBlocked = true; cfg[1006].bBindOutScreen = true; 
                cfg[1006].MaxWidgetNum = 99; cfg[1006].MaxShowDistance = 6000000; 
                cfg[1006].bScaleByDistance = false; cfg[1006].BindSocketName = "root"; 
                cfg[1006].bUseLuaWorldSocketName = true; cfg[1006].WorldPositionOffset = FVector(0, 0, -30) 
            end 
            cfg[8888] = { 
                UIPathName = "/Game/Mod/EvoBase/BluePrints/UIBP/QuickSign/QuickSign_TipHitEnemy_UIBP_New.QuickSign_TipHitEnemy_UIBP_New_C",
                MaxWidgetNum = 99, MaxShowDistance = 6000000, bBindOutScreen = true, bBindBlocked = true, 
                bIsBindingActor = true, BindSocketName = "head", bUseLuaWorldSocketName = true, 
                WorldPositionOffset = FVector(0, 0, 30), bNeedPreLoad = true, Priority = 2 
            } 
            cfg[9999] = { 
                UIPathName = "/Game/Mod/EvoBase/BluePrints/UIBP/QuickSign/QuickSign_TipHitEnemy_UIBP_New.QuickSign_TipHitEnemy_UIBP_New_C",
                MaxWidgetNum = 99, MaxShowDistance = 6000000, bBindOutScreen = true, bBindBlocked = true, 
                bIsBindingActor = true, BindSocketName = "head", bUseLuaWorldSocketName = true, 
                WorldPositionOffset = FVector(0, 0, 50), bNeedPreLoad = true, Priority = 2 
            } 
        end 
        ApplyCfg(currentMarkCfg) 
        for k, cfg in pairs(package.loaded) do 
            if type(k) == "string" and string.find(k, "ScreenMarkConfig") and type(cfg) == "table" then ApplyCfg(cfg) end 
        end 
    end)
    _G.BNTMODState.NativeESPReady = true 
    Notify("Native ESP System Initialized") 
end

local function GetAllSkeletalMeshes(enemy, markData)
    local curTime = os.clock()
    if markData and markData.CachedMeshes and markData.CachedMeshTime and (curTime - markData.CachedMeshTime) < MESH_CACHE_TIME then
        local validMeshes = {}
        for _, cachedMesh in ipairs(markData.CachedMeshes) do
            if Valid(cachedMesh) then table.insert(validMeshes, cachedMesh) end
        end
        markData.CachedMeshes = validMeshes
        return validMeshes
    end
    local meshes = {}
    if Valid(enemy.Mesh) then table.insert(meshes, enemy.Mesh) end
    pcall(function()
        local SkeletalMeshClass = import("SkeletalMeshComponent")
        if SkeletalMeshClass and type(enemy.GetComponentsByClass) == "function" then
            local childs = enemy:GetComponentsByClass(SkeletalMeshClass)
            if childs then
                local count = type(childs.Num) == "function" and childs:Num() or #childs
                for i = 1, count do
                    local comp = type(childs.Get) == "function" and childs:Get(i-1) or childs[i]
                    if Valid(comp) and comp ~= enemy.Mesh then table.insert(meshes, comp) end
                end
            end
        end
    end)
    if markData then
        markData.CachedMeshes = meshes
        markData.CachedMeshTime = curTime
    end
    return meshes
end

-- ========================================== 
-- COLOR BODY NEW (Wall & Color Purple/Yellow)
-- ========================================== 
local function ApplyColorBodyNew(enemy, markData)
    pcall(function()
        -- Kích hoạt Console Command nếu chưa bật (Chỉ gọi 1 lần)
        if not _G.ConsoleNewWallReady then
            local KismetSystemLibrary = import("KismetSystemLibrary")
            local world = slua.getWorld()
            if KismetSystemLibrary and world then
                KismetSystemLibrary.ExecuteConsoleCommand(world, "r.EnableDrawDyeingColor 1")
                KismetSystemLibrary.ExecuteConsoleCommand(world, "r.CustomDepth 3")
                KismetSystemLibrary.ExecuteConsoleCommand(world, "r.IdeaOutline.Enable 1")
                KismetSystemLibrary.ExecuteConsoleCommand(world, "r.Highlight.Enable 1")
                _G.ConsoleNewWallReady = true
            end
        end

        -- Lấy toàn bộ Mesh của kẻ địch
        local meshes = GetAllSkeletalMeshes(enemy, markData)
        
        -- Thêm lưới của vũ khí đang cầm trên tay
        local weapon = nil
        pcall(function() weapon = enemy:GetCurrentWeapon() end)
        if slua.isValid(weapon) and slua.isValid(weapon.Mesh) then
            table.insert(meshes, weapon.Mesh)
        end

        local isBot = markData.AK_IS_BOT or false
        local currentMeshCount = #meshes
        
        -- [TỐI ƯU FPS TUYỆT ĐỐI] - CHẾ ĐỘ NGỦ ĐÔNG (CACHE)
        -- Tạo mã băm nhận diện: Nếu số lượng quần áo/súng của địch không đổi, bỏ qua vòng lặp C++ cực nặng bên dưới
        local stateHash = (isBot and "BOT" or "PLAYER") .. "_" .. tostring(currentMeshCount)
        
        if markData.LastColorNewHash == stateHash and markData.ColorNewApplied then
            return -- Mọi thứ đã được tô màu trước đó, ngắt hàm tại đây để tránh đốt CPU!
        end
        
        -- Nếu có sự thay đổi (mới bật, địch đổi súng, lụm đồ), tiến hành cập nhật màu và lưu Cache
        markData.LastColorNewHash = stateHash
        markData.ColorNewApplied = true

        -- Chỉ Load bộ màu khi thực sự cần xử lý
        local LinearColorClass = import("LinearColor") or _G.FLinearColor
        local c_vis = LinearColorClass and LinearColorClass(0, 100, 0, 1) or {R=0, G=100, B=0, A=1}
        local c_occ = LinearColorClass and LinearColorClass(100, 0, 0, 1) or {R=100, G=0, B=0, A=1}
        local c_bVis = LinearColorClass and LinearColorClass(49, 48, 0, 100) or {R=49, G=48, B=0, A=100}
        local c_bOcc = LinearColorClass and LinearColorClass(9, 1.5, 45, 100) or {R=9, G=1.5, B=45, A=100}

        local visColor = isBot and c_bVis or c_vis
        local occColor = isBot and c_bOcc or c_occ

        for _, mesh in ipairs(meshes) do
            if Valid(mesh) then
                pcall(function()
                    if type(mesh.SetDrawDyeing) == "function" then
                        mesh:SetDrawDyeing(true)
                        mesh:SetDrawDyeingMode(1)
                        mesh:SetVisibleDyeingColor(visColor)
                        mesh:SetOccludedDyeingColor(occColor)
                        mesh:SetDyeingColorFadeDistance(99999.0)
                        mesh:SetDyeingColorMinMaxDistance(0.0, 99999.0)
                        mesh:SetDrawHighlight(true)
                        mesh:OverrideHighlightColor(visColor)
                        mesh:SetHighlightCanBeOccluded(false)
                        mesh:SetDrawIdeaOutline(true)
                        mesh:SetIdeaOutlineNew(true)
                        mesh:SetIdeaOutlineOcclusionHighlight(true)
                        mesh:OverrideIdeaOutlineColor(visColor)
                        mesh:SetIdeaOutlineOcclusionColor(occColor)
                        mesh:OverrideIdeaOutlineThickness(20.0)
                        mesh:SetIdeaOverrideOutlineAndOcclusion(true)
                        mesh:SetRenderCustomDepth(true)
                        mesh:SetCustomDepthStencilValue(255)
                    end
                end)
            end
        end
    end)
end

local function UndoColorBodyNew(enemy, markData)
    pcall(function()
        if markData.ColorNewApplied then
            local meshes = GetAllSkeletalMeshes(enemy, markData)
            local weapon = nil
            pcall(function() weapon = enemy:GetCurrentWeapon() end)
            if slua.isValid(weapon) and slua.isValid(weapon.Mesh) then
                table.insert(meshes, weapon.Mesh)
            end

            for _, mesh in ipairs(meshes) do
                if Valid(mesh) then
                    pcall(function()
                        if type(mesh.SetDrawDyeing) == "function" then
                            mesh:SetDrawDyeing(false)
                            mesh:SetDrawHighlight(false)
                            mesh:SetDrawIdeaOutline(false)
                            mesh:SetRenderCustomDepth(false)
                        end
                    end)
                end
            end
            markData.ColorNewApplied = false
            markData.LastColorNewHash = "" -- Xóa Cache để lần sau bật lại sẽ tính toán lại mượt mà
        end
    end)
end


-- ========================================== 
-- AIMBOT SYSTEM
-- ========================================== 
_G.GetEnemyTargetsFromActors = function(radius)
    local result = {}
    local player = GameplayData.GetPlayerCharacter()
    if not slua.isValid(player) then return result end
    local allCharacters = {}
    if GameplayData.GetAllPlayerCharacters then
        allCharacters = GameplayData.GetAllPlayerCharacters()
    elseif GameplayData.GameCharacters then
        for _, char in pairs(GameplayData.GameCharacters) do table.insert(allCharacters, char) end
    end
    local myTeam = player:GetTeamID()
    for _, actor in pairs(allCharacters) do
        if slua.isValid(actor) and actor ~= player and actor.GetTeamID and actor:IsAlive() then
            if actor:GetTeamID() ~= myTeam then
                local dist = player:GetDistanceTo(actor)
                if dist <= radius then table.insert(result, actor) end
            end
        end
    end
    return result
end

_G.AimTouch = function()
    pcall(function()
        if not _G.BNTMODConfig.AimTouchEnable then return end
        local player = GameplayData.GetPlayerCharacter()
        if not slua.isValid(player) then return end
        local pc = player:GetPlayerControllerSafety()
        if not slua.isValid(pc) then return end
        local isFiring = player.bIsWeaponFiring
        local isADS = player.bIsGunADS
        local weapon = player.WeaponManagerComponent and player.WeaponManagerComponent.CurrentWeaponReplicated
        if not weapon and type(player.GetCurrentShootWeapon) == "function" then weapon = player:GetCurrentShootWeapon() end
        
        local isShotgun = false
        local isSniper = false
        local currentAmmo = 1
        
        if slua.isValid(weapon) then
            local wID = type(weapon.GetWeaponID) == "function" and weapon:GetWeaponID() or 0
            local wName = type(weapon.GetWeaponName) == "function" and weapon:GetWeaponName() or ""
            if (wID >= 1030000 and wID < 1040000) or wName:find("S686") or wName:find("S1897") or wName:find("S12") or wName:find("DBS") or wName:find("M1014") then isShotgun = true end
            if wName:find("Kar98") or wName:find("M24") or wName:find("AWM") or wName:find("Mosin") or wName:find("Win94") or wName:find("AMR") or wName:find("SKS") or wName:find("SLR") or wName:find("Mini") or wName:find("Mk14") or wName:find("QBU") or wName:find("Mk12") or wName:find("VSS") then isSniper = true end
            if type(weapon.GetCurrentAmmo) == "function" then currentAmmo = weapon:GetCurrentAmmo()
            elseif weapon.ShootWeaponComponent and type(weapon.ShootWeaponComponent.GetCurrentAmmo) == "function" then currentAmmo = weapon.ShootWeaponComponent:GetCurrentAmmo()
            elseif weapon.CurrentAmmo ~= nil then currentAmmo = weapon.CurrentAmmo end
        end

        if _G.BNTMODState.IsAutoFiring then
            pcall(function()
                player.bIsWeaponFiring = false
                if type(player.SetIsWeaponFiring) == "function" then player:SetIsWeaponFiring(false) end
                if slua.isValid(pc) and type(pc.SetIsWeaponFiring) == "function" then pc:SetIsWeaponFiring(false) end
                local wepMgr = player.WeaponManagerComponent
                if slua.isValid(wepMgr) then wepMgr.bIsWeaponFiring = false end
            end)
            _G.BNTMODState.IsAutoFiring = false
        end

        if isShotgun and currentAmmo <= 0 then return end

        local cond = 2
        local prioMode = 1
        local boneIdx = 1
        local speedVal = 50
        local fovVal = 30
        local maxDistMeters = 50
        local useVisCheck = false
        local igKnock = false
        local igBot = false
        local predVal = 0 
        local recoilCompVal = 0 

        if isShotgun and _G.BNTMODConfig.AimTouchSG then
            cond = _G.BNTMODState.CustomTextData.AimTouchSGCond or 1
            if _G.BNTMODConfig.AimTouchSGAutoFire then cond = 2 end
            if cond == 1 and not isFiring then return end
            prioMode = _G.BNTMODState.CustomTextData.AimTouchSGPrio or 1
            boneIdx = _G.BNTMODState.CustomTextData.AimTouchSGBone or 2
            speedVal = _G.BNTMODState.CustomTextData.AimTouchSGSpeed or 80
            fovVal = _G.BNTMODState.CustomTextData.AimTouchSGFOV or 40
            maxDistMeters = _G.BNTMODState.CustomTextData.AimTouchSGDist or 30
            useVisCheck = _G.BNTMODConfig.AimTouchSGVisCheck
            igKnock = _G.BNTMODConfig.AimTouchSGIgKnock
            igBot = _G.BNTMODConfig.AimTouchSGIgBot
        elseif isADS then
            if isSniper and _G.BNTMODConfig.AimTouchScopeSniper then
                cond = _G.BNTMODState.CustomTextData.AimTouchSniperCond or 2
                if cond == 1 and not isFiring then return end
                prioMode = _G.BNTMODState.CustomTextData.AimTouchSniperPrio or 1
                boneIdx = _G.BNTMODState.CustomTextData.AimTouchSniperBone or 1
                speedVal = _G.BNTMODState.CustomTextData.AimTouchSniperSpeed or 30
                fovVal = _G.BNTMODState.CustomTextData.AimTouchSniperFOV or 20
                maxDistMeters = _G.BNTMODState.CustomTextData.AimTouchSniperDist or 400
                useVisCheck = _G.BNTMODConfig.AimTouchSniperVisCheck
                igKnock = _G.BNTMODConfig.AimTouchSniperIgKnock
                igBot = _G.BNTMODConfig.AimTouchSniperIgBot
                predVal = _G.BNTMODState.CustomTextData.AimTouchSniperPred or 0
            elseif _G.BNTMODConfig.AimTouchScopeAll then
                cond = _G.BNTMODState.CustomTextData.AimTouchScopeCond or 1
                if cond == 1 and not isFiring then return end
                prioMode = _G.BNTMODState.CustomTextData.AimTouchScopePrio or 1
                boneIdx = _G.BNTMODState.CustomTextData.AimTouchScopeBone or 2
                speedVal = _G.BNTMODState.CustomTextData.AimTouchScopeSpeed or 40
                fovVal = _G.BNTMODState.CustomTextData.AimTouchScopeFOV or 20
                maxDistMeters = _G.BNTMODState.CustomTextData.AimTouchScopeDist or 300
                useVisCheck = _G.BNTMODConfig.AimTouchScopeVisCheck
                igKnock = _G.BNTMODConfig.AimTouchScopeIgKnock
                igBot = _G.BNTMODConfig.AimTouchScopeIgBot
                predVal = _G.BNTMODState.CustomTextData.AimTouchScopePred or 0
                recoilCompVal = _G.BNTMODState.CustomTextData.AimTouchScopeRecoil or 0
            else return end
        else
            if not _G.BNTMODConfig.AimTouchHipfire then return end
            cond = _G.BNTMODState.CustomTextData.AimTouchHipCond or 1
            if cond == 1 and not isFiring then return end 
            prioMode = _G.BNTMODState.CustomTextData.AimTouchHipPrio or 1
            boneIdx = _G.BNTMODState.CustomTextData.AimTouchHipBone or 1
            speedVal = _G.BNTMODState.CustomTextData.AimTouchHipSpeed or 50
            fovVal = _G.BNTMODState.CustomTextData.AimTouchHipFOV or 30
            maxDistMeters = _G.BNTMODState.CustomTextData.AimTouchHipDist or 250
            useVisCheck = _G.BNTMODConfig.AimTouchHipVisCheck
            igKnock = _G.BNTMODConfig.AimTouchHipIgKnock
            igBot = _G.BNTMODConfig.AimTouchHipIgBot
        end

        local currentMaxDist = maxDistMeters * 100 
        local enemies = _G.GetEnemyTargetsFromActors(currentMaxDist)
        if not enemies or #enemies == 0 then return end
        
        local FVector2D = import("Vector2D")
        local UGameplayStatics = import("GameplayStatics")
        local KismetMathLibrary = import("KismetMathLibrary")
        
        local camManager = UGameplayStatics.GetPlayerCameraManager(pc, 0)
        if not slua.isValid(camManager) then return end
        local camLoc = camManager:GetCameraLocation()
        if not camLoc then return end
        
        local ui_util = require("client.common.ui_util")
        if not ui_util then return end
        local viewportSize = ui_util.GetViewportSize()
        if not viewportSize then return end
        
        local centerX = viewportSize.X * 0.5
        local centerY = viewportSize.Y * 0.5
        local FOV_RADIUS = (fovVal / 100.0) * (viewportSize.X / 2.0)
        
        local bestTarget = nil
        local bestScore = 99999999 
        
        local selBoneName = "head"
        if boneIdx == 1 then selBoneName = "head"
        elseif boneIdx == 2 then selBoneName = "spine_03"
        elseif boneIdx == 3 then selBoneName = "spine_01"
        elseif boneIdx == 4 then selBoneName = "pelvis" end

        for i, target in ipairs(enemies) do
            if not slua.isValid(target) then goto continue end
            if igKnock and target.HealthStatus == 1 then goto continue end
            if igBot then
                local tIsBot = false
                if target.bIsAI == true or target.IsAI == true then tIsBot = true end
                local pState = target.PlayerState
                if slua.isValid(pState) and (pState.bIsABot or pState.bIsBot) then tIsBot = true end
                if tIsBot then goto continue end
            end
            if useVisCheck then
                local curTime = os.clock()
                local tId = type(target.GetUniqueID) == "function" and target:GetUniqueID() or tostring(target)
                _G.AimTouchVisCache = _G.AimTouchVisCache or {}
                if not _G.AimTouchVisCache[tId] or (curTime - _G.AimTouchVisCache[tId].time) > 0.3 then
                    local isHidden = true
                    pcall(function() if pc:LineOfSightTo(target) then isHidden = false end end)
                    _G.AimTouchVisCache[tId] = { hidden = isHidden, time = curTime }
                end
                if _G.AimTouchVisCache[tId].hidden then goto continue end
            end
            local tPos = target:GetBonePos(selBoneName, {X=0, Y=0, Z=0})
            if not tPos or (tPos.X == 0 and tPos.Y == 0 and tPos.Z == 0) then
                if type(target.GetSocketLocation) == "function" then tPos = target:GetSocketLocation(selBoneName) end
            end
            if not tPos or (tPos.X == 0 and tPos.Y == 0 and tPos.Z == 0) then
                if type(target.K2_GetActorLocation) == "function" then
                    tPos = target:K2_GetActorLocation()
                    if tPos then
                        if boneIdx == 1 then tPos.Z = tPos.Z + 70
                        elseif boneIdx == 2 then tPos.Z = tPos.Z + 40
                        elseif boneIdx == 3 then tPos.Z = tPos.Z + 20 end
                    end
                end
            end
            if not tPos or (tPos.X == 0 and tPos.Y == 0 and tPos.Z == 0) then goto continue end
            local screen = FVector2D()
            local success = pc:ProjectWorldLocationToScreen(tPos, screen, false)
            if not success or screen.X <= 0 or screen.Y <= 0 then goto continue end
            local dx = screen.X - centerX
            local dy = screen.Y - centerY
            local distScreen = math.sqrt(dx*dx + dy*dy)
            if distScreen > FOV_RADIUS then goto continue end
            local currentScore = distScreen
            if prioMode == 2 then currentScore = player:GetDistanceTo(target)
            elseif prioMode == 3 then currentScore = target.Health or 100
            elseif prioMode == 4 then 
                local hp = target.Health or 100
                local maxhp = target.HealthMax or 100
                if maxhp <= 0 then maxhp = 100 end
                currentScore = hp / maxhp
            end
            if currentScore < bestScore then
                bestScore = currentScore
                bestTarget = target
            end
            ::continue::
        end
        
        if not slua.isValid(bestTarget) then return end
        
        local finalBonePos = bestTarget:GetBonePos(selBoneName, {X=0, Y=0, Z=0})
        if not finalBonePos or (finalBonePos.X == 0 and finalBonePos.Y == 0 and finalBonePos.Z == 0) then
            if type(bestTarget.GetSocketLocation) == "function" then finalBonePos = bestTarget:GetSocketLocation(selBoneName) end
        end
        if not finalBonePos or (finalBonePos.X == 0 and finalBonePos.Y == 0 and finalBonePos.Z == 0) then
            if type(bestTarget.K2_GetActorLocation) == "function" then
                finalBonePos = bestTarget:K2_GetActorLocation()
                if finalBonePos then
                    if boneIdx == 1 then finalBonePos.Z = finalBonePos.Z + 70
                    elseif boneIdx == 2 then finalBonePos.Z = finalBonePos.Z + 40
                    elseif boneIdx == 3 then finalBonePos.Z = finalBonePos.Z + 20 end
                end
            end
        end
        if not finalBonePos or (finalBonePos.X == 0 and finalBonePos.Y == 0 and finalBonePos.Z == 0) then return end
        
        if predVal > 0 then
            pcall(function()
                local tVelocity = nil
                if type(bestTarget.GetVelocity) == "function" then tVelocity = bestTarget:GetVelocity() end
                if tVelocity and (tVelocity.X ~= 0 or tVelocity.Y ~= 0) then
                    local distToEnemy = player:GetDistanceTo(bestTarget) / 100.0
                    local ToF = (distToEnemy / 800.0) * (predVal / 50.0) 
                    finalBonePos.X = finalBonePos.X + (tVelocity.X * ToF)
                    finalBonePos.Y = finalBonePos.Y + (tVelocity.Y * ToF)
                end
            end)
        end

        local rot = KismetMathLibrary.FindLookAtRotation(camLoc, finalBonePos)
        if not rot then return end
        local currentRot = pc:GetControlRotation()
        if not currentRot then return end
        local deltaYaw = rot.Yaw - currentRot.Yaw
        local deltaPitch = rot.Pitch - currentRot.Pitch
        if isADS then
            local camRot = nil
            if type(camManager.GetCameraRotation) == "function" then camRot = camManager:GetCameraRotation() end
            if camRot then
                deltaYaw = deltaYaw - (camRot.Yaw - currentRot.Yaw)
                deltaPitch = deltaPitch - (camRot.Pitch - currentRot.Pitch)
            end
        end
        if deltaYaw > 180 then deltaYaw = deltaYaw - 360 end
        if deltaYaw < -180 then deltaYaw = deltaYaw + 360 end
        if deltaPitch > 180 then deltaPitch = deltaPitch - 360 end
        if deltaPitch < -180 then deltaPitch = deltaPitch + 360 end
        local smoothFactor = 0.0
        if speedVal >= 100 then smoothFactor = 1.0
        else
            smoothFactor = (speedVal / 100.0) * 0.3
            if smoothFactor < 0.01 then smoothFactor = 0.01 end
        end
        local finalPitch = currentRot.Pitch + (deltaPitch * smoothFactor)
        local finalYaw = currentRot.Yaw + (deltaYaw * smoothFactor)
        if recoilCompVal > 0 and isFiring then
            local pullDownForce = (recoilCompVal / 50.0) * 1.5
            finalPitch = finalPitch - pullDownForce
        end
        local finalRot = { Pitch = finalPitch, Yaw = finalYaw, Roll = 0 }
        pc:SetControlRotation(finalRot, "AimTouch")
        
        if isShotgun and _G.BNTMODConfig.AimTouchSGAutoFire then
            pcall(function()
                local distToTarget = player:GetDistanceTo(bestTarget) / 100
                if distToTarget <= maxDistMeters then
                    player.bIsWeaponFiring = true
                    if type(player.SetIsWeaponFiring) == "function" then player:SetIsWeaponFiring(true) end
                    if slua.isValid(pc) and type(pc.SetIsWeaponFiring) == "function" then pc:SetIsWeaponFiring(true) end
                    local wepMgr = player.WeaponManagerComponent
                    if slua.isValid(wepMgr) then wepMgr.bIsWeaponFiring = true end
                    local currentWep = player:GetCurrentWeapon()
                    if slua.isValid(currentWep) and type(currentWep.StartFire) == "function" then currentWep:StartFire() end
                    _G.BNTMODState.IsAutoFiring = true
                end
            end)
        end
    end)
end

-- ========================================== 
-- MAIN LOOP
-- ========================================== 
local function MainLoop() 
    if isExpired then return end

    if _G.BNTMODState.CustomTextData == nil then 
        _G.BNTMODState.CustomTextData = {OuterSpeed = 10, InnerSpeed = 10, HRecoil = 0.3, VRecoil = 0.3, IpadViewFOV = 120, AimTouchHipPrio = 1, AimTouchHipBone = 1, AimTouchHipCond = 1, AimTouchHipSpeed = 50, AimTouchHipFOV = 30, AimTouchHipDist = 250, AimTouchSGPrio = 1, AimTouchSGBone = 2, AimTouchSGCond = 1, AimTouchSGSpeed = 80, AimTouchSGFOV = 40, AimTouchSGDist = 30, AimTouchScopePrio = 1, AimTouchScopeBone = 2, AimTouchScopeCond = 1, AimTouchScopeSpeed = 40, AimTouchScopeFOV = 20, AimTouchScopeDist = 300, AimTouchSniperPrio = 1, AimTouchSniperBone = 1, AimTouchSniperCond = 2, AimTouchSniperSpeed = 30, AimTouchSniperFOV = 20, AimTouchSniperDist = 400, MortarCond = 2, MortarSpeed = 2, MortarFOV = 2, MortarDist = 2}
    end

    local okData, GameplayData = pcall(require, "GameLua.GameCore.Data.GameplayData") 
    if not okData or not GameplayData then return end 
    local pc = GameplayData.GetPlayerController() 
    local localPlayer = nil
    if Valid(pc) then localPlayer = pc:GetPlayerCharacterSafety() end 

    if not Valid(localPlayer) then 
        if _G.BNTMODState.TrackedMarks then
            for markId, _ in pairs(_G.BNTMODState.TrackedMarks) do SafeRemoveMark(markId) end
        end
        _G.BNTMODState.TrackedMarks = {} 
        for key, data in pairs(_G.BNTMODState.EnemyMarks) do
            if data and data.MIDs then
                for meshStr, midTable in pairs(data.MIDs) do
                    for k, _ in pairs(midTable) do midTable[k] = nil end
                end
                data.MIDs = nil
            end
        end
        _G.BNTMODState.EnemyMarks = {}
        _G.BNTMODState.PrevGraphicsState = {}
        return 
    end

    local Cached_MyHUD = pc and pc.MyHUD or nil

    if _G.BNTMODConfig.UnlockFPS then InitializeGraphicsUnlock() end
    InitializeNativeESP()
    ShowBNTMODVIPMenu()
    
    if _G.BNTMODConfig.IpadView and _G.BNTMODState.CustomTextData then
        pcall(function()
            local targetTPP = _G.BNTMODState.CustomTextData.IpadViewFOV or 120
            local uTPPCam = localPlayer.ThirdPersonCameraComponent
            if Valid(uTPPCam) and not localPlayer.bIsWeaponAiming then
                if uTPPCam.FieldOfView ~= targetTPP then uTPPCam.FieldOfView = targetTPP end
            end
        end)
    else
        pcall(function()
            local uTPPCam = localPlayer.ThirdPersonCameraComponent
            if Valid(uTPPCam) and not localPlayer.bIsWeaponAiming then
                if uTPPCam.FieldOfView ~= 80 then uTPPCam.FieldOfView = 80 end
            end
        end)
    end

    pcall(function()
        if Valid(pc) then
            if pc.HiggsBoson then pc.HiggsBoson.bMHActive = false; pc.HiggsBoson.bCallPreReplication = false end
            if pc.HiggsBosonComponent then pc.HiggsBosonComponent.bMHActive = false; pc.HiggsBosonComponent.bCallPreReplication = false end
        end
    end)
   
           
    -- ========================================== 
    -- GRAPHICS: WhiteBody REMOVED, ColorBodyNew PRESENT
    -- ========================================== 
    pcall(function()
        local lsg = require("client.slua.logic.setting.logic_setting_graphics")
        local gi = lsg.GetGameInstance()
        if gi then
            if _G.BNTMODConfig.RemoveGrass and not _G.BNTMODState.PrevGraphicsState.RemoveGrass then
                gi:ExecuteCMD("grass.DensityScale", "0")
                gi:ExecuteCMD("grass.DiscardDataOnLoad", "1")
                _G.BNTMODState.PrevGraphicsState.RemoveGrass = true
            elseif not _G.BNTMODConfig.RemoveGrass and _G.BNTMODState.PrevGraphicsState.RemoveGrass then
                gi:ExecuteCMD("grass.DensityScale", "1")
                gi:ExecuteCMD("grass.DiscardDataOnLoad", "0")
                _G.BNTMODState.PrevGraphicsState.RemoveGrass = false
            end
            if _G.BNTMODConfig.RemoveFog and not _G.BNTMODState.PrevGraphicsState.RemoveFog then
                gi:ExecuteCMD("r.SkyAtmosphere", "1") 
                gi:ExecuteCMD("r.Fog", "0")           
                gi:ExecuteCMD("r.VolumetricFog", "0") 
                _G.BNTMODState.PrevGraphicsState.RemoveFog = true
            elseif not _G.BNTMODConfig.RemoveFog and _G.BNTMODState.PrevGraphicsState.RemoveFog then
                gi:ExecuteCMD("r.SkyAtmosphere", "1") 
                gi:ExecuteCMD("r.Fog", "1")           
                gi:ExecuteCMD("r.VolumetricFog", "1") 
                _G.BNTMODState.PrevGraphicsState.RemoveFog = false
            end            
            if _G.BNTMODConfig.RemoveTrees and not _G.BNTMODState.PrevGraphicsState.RemoveTrees then
                gi:ExecuteCMD("foliage.DensityScale", "0")
                gi:ExecuteCMD("r.Foliage.DensityScale", "0")
                gi:ExecuteCMD("foliage.MinimumScreenSize", "10000")
                gi:ExecuteCMD("r.DisableTreeRender", "1")
                _G.BNTMODState.PrevGraphicsState.RemoveTrees = true
            elseif not _G.BNTMODConfig.RemoveTrees and _G.BNTMODState.PrevGraphicsState.RemoveTrees then
                gi:ExecuteCMD("foliage.DensityScale", "1")
                gi:ExecuteCMD("r.Foliage.DensityScale", "1")
                gi:ExecuteCMD("foliage.MinimumScreenSize", "0.0001")
                gi:ExecuteCMD("r.DisableTreeRender", "0")
                _G.BNTMODState.PrevGraphicsState.RemoveTrees = false
            end            
            -- ColorBodyNew graphics setup (WhiteBody block REMOVED)
            if _G.BNTMODConfig.BlackSky and not _G.BNTMODState.PrevGraphicsState.BlackSky then
                gi:ExecuteCMD("r.CylinderMaxDrawHeight", "9999")
                _G.BNTMODState.PrevGraphicsState.BlackSky = true
            elseif not _G.BNTMODConfig.BlackSky and _G.BNTMODState.PrevGraphicsState.BlackSky then
                gi:ExecuteCMD("r.CylinderMaxDrawHeight", "0000")
                _G.BNTMODState.PrevGraphicsState.BlackSky = false
            end
        end
    end)


-- ============================================================================
-- WORKING KEY SYSTEM (Extracted from LunarLoginRuntime)
-- ============================================================================

local MasterLicenseConfig = {
    url = 'https://key.authapi.xyz/server', game = 'BGMI',
    timeout = 10, clockSkew = 120, expiryPath = nil,
    manualExpiry = "2026-12-31 23:59:59", tamperTolerance = 5,
    secret = 'Vm8Lk7Uj2JmsjCPVPVjrLa7zgfx3uz5E',
}

local MasterLicenseCore = (function()
    local Primitives = (function()
        local floor, abs, max = math.floor, math.abs, math.max
        local byte, char, format = string.byte, string.char, string.format
        local U32 = 4294967296
        local AND, XOR = {}, {}
        for a = 0, 15 do for b = 0, 15 do
            local av, bv, both, different, place = a, b, 0, 0, 1
            for _ = 1, 4 do
                local x, y = av % 2, bv % 2
                if x == 1 and y == 1 then both = both + place end
                if x ~= y then different = different + place end
                av, bv, place = floor(av / 2), floor(bv / 2), place * 2
            end
            AND[a * 16 + b], XOR[a * 16 + b] = both, different
        end end
        local function bitop(a, b, lookup)
            local value, place = 0, 1
            for _ = 1, 8 do
                value = value + lookup[(a % 16) * 16 + b % 16] * place
                a, b, place = floor(a / 16), floor(b / 16), place * 16
            end
            return value
        end
        local function band(a, b) return bitop(a, b, AND) end
        local function bxor(a, b) return bitop(a, b, XOR) end
        local function rol(value, amount)
            local divisor = 2 ^ (32 - amount)
            return (value % divisor) * 2 ^ amount + floor(value / divisor)
        end
        local function little32(value)
            return char(value % 256, floor(value / 256) % 256,
                floor(value / 65536) % 256, floor(value / 16777216) % 256)
        end
        local K = {
            0xd76aa478,0xe8c7b756,0x242070db,0xc1bdceee,0xf57c0faf,0x4787c62a,0xa8304613,0xfd469501,
            0x698098d8,0x8b44f7af,0xffff5bb1,0x895cd7be,0x6b901122,0xfd987193,0xa679438e,0x49b40821,
            0xf61e2562,0xc040b340,0x265e5a51,0xe9b6c7aa,0xd62f105d,0x02441453,0xd8a1e681,0xe7d3fbc8,
            0x21e1cde6,0xc33707d6,0xf4d50d87,0x455a14ed,0xa9e3e905,0xfcefa3f8,0x676f02d9,0x8d2a4c8a,
            0xfffa3942,0x8771f681,0x6d9d6122,0xfde5380c,0xa4beea44,0x4bdecfa9,0xf6bb4b60,0xbebfbc70,
            0x289b7ec6,0xeaa127fa,0xd4ef3085,0x04881d05,0xd9d4d039,0xe6db99e5,0x1fa27cf8,0xc4ac5665,
            0xf4292244,0x432aff97,0xab9423a7,0xfc93a039,0x655b59c3,0x8f0ccc92,0xffeff47d,0x85845dd1,
            0x6fa87e4f,0xfe2ce6e0,0xa3014314,0x4e0811a1,0xf7537e82,0xbd3af235,0x2ad7d2bb,0xeb86d391
        }
        local SHIFT = {7,12,17,22,5,9,14,20,4,11,16,23,6,10,15,21}
        local function md5_raw(input)
            assert(type(input) == "string", "MD5 input must be a string")
            local size = #input
            local message = input .. char(128) .. string.rep(char(0), (55 - size) % 64)
                .. little32((size * 8) % U32) .. little32(floor(size / 536870912))
            local h0, h1, h2, h3 = 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476
            local words = {}
            for offset = 1, #message, 64 do
                for j = 0, 15 do
                    local a, b, c, d = byte(message, offset + j * 4, offset + j * 4 + 3)
                    words[j] = a + b * 256 + c * 65536 + d * 16777216
                end
                local a, b, c, d = h0, h1, h2, h3
                for i = 0, 63 do
                    local f, g, shiftBase
                    if i < 16 then
                        f, g, shiftBase = band(b, c) + band(U32 - 1 - b, d), i, 0
                    elseif i < 32 then
                        f, g, shiftBase = band(d, b) + band(U32 - 1 - d, c), (5 * i + 1) % 16, 4
                    elseif i < 48 then
                        f, g, shiftBase = bxor(bxor(b, c), d), (3 * i + 5) % 16, 8
                    else
                        local bOrNotD = U32 - 1 - band(U32 - 1 - b, d)
                        f, g, shiftBase = bxor(c, bOrNotD), (7 * i) % 16, 12
                    end
                    local nextB = (b + rol((a + f + K[i + 1] + words[g]) % U32,
                        SHIFT[shiftBase + i % 4 + 1])) % U32
                    a, b, c, d = d, nextB, b, c
                end
                h0, h1, h2, h3 = (h0 + a) % U32, (h1 + b) % U32, (h2 + c) % U32, (h3 + d) % U32
            end
            return little32(h0) .. little32(h1) .. little32(h2) .. little32(h3)
        end
        local function hex(input)
            return (input:gsub(".", function(c) return format("%02x", byte(c)) end))
        end
        local function md5(input) return hex(md5_raw(input)) end
        local function form_encode(input)
            assert(type(input) == "string", "Form value must be a string")
            return (input:gsub("[^A-Za-z0-9%-%._~ ]", function(c)
                return format("%%%02X", byte(c)) end):gsub(" ", "+"))
        end
        local function constant_time_equal(a, b)
            if type(a) ~= "string" or type(b) ~= "string" then return false end
            local difference = abs(#a - #b)
            for i = 1, max(#a, #b) do
                difference = difference + abs((byte(a, i) or 0) - (byte(b, i) or 0))
            end
            return difference == 0
        end
        local function name_uuid(input)
            local digest = md5_raw(input)
            local h = hex(digest:sub(1,6) .. char(byte(digest,7) % 16 + 48)
                .. digest:sub(8,8) .. char(byte(digest,9) % 64 + 128) .. digest:sub(10))
            return h:sub(1,8) .. "-" .. h:sub(9,12) .. "-" .. h:sub(13,16)
                .. "-" .. h:sub(17,20) .. "-" .. h:sub(21,32)
        end
        return {md5 = md5, md5_raw = md5_raw, form_encode = form_encode,
                constant_time_equal = constant_time_equal, name_uuid = name_uuid}
    end)()

    local SESSION_KEY = '__LunarLicenseSessionV7_NEW'
    local function loadSession()
        local t=rawget(_G,SESSION_KEY)
        if type(t)=='table' and t.authorized==true and t.scope==licenseScope then return t end
    end
    local function saveSession(expiresAt)
        _G[SESSION_KEY]={authorized=true,expiresAt=expiresAt,scope=licenseScope}
    end
    local function clearSession() _G[SESSION_KEY]=nil end

    local CreateLocalExpiry = function(cfg)
        local E = {}
        local expiredText = 'Mod expired. DM @GFEyollo '
        local tamperText  = "Don't be over smart"
        local blockedMessage, blockedPhase
        local function finite(n) return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge end
        local function parse(text)
            if type(text) ~= 'string' then return nil end
            local y,m,d,h,n,s = text:match('^(%d%d%d%d)%-(%d%d)%-(%d%d) (%d%d):(%d%d):(%d%d)$')
            y,m,d,h,n,s = tonumber(y),tonumber(m),tonumber(d),tonumber(h),tonumber(n),tonumber(s)
            if not y or not m or not d or not h or not n or not s or y < 1970 or y > 9999 or m < 1 or m > 12 or h > 23 or n > 59 or s > 59 then return nil end
            local leap = y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0)
            local months = {31, leap and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31}
            if d < 1 or d > months[m] then return nil end
            local prior = y - 1
            local days = 365 * (y - 1970) + math.floor(prior / 4) - math.floor(1969 / 4)
                - math.floor(prior / 100) + math.floor(1969 / 100)
                + math.floor(prior / 400) - math.floor(1969 / 400)
            for i = 1, m - 1 do days = days + months[i] end
            return (days + d - 1) * 86400 + h * 3600 + n * 60 + s - 6 * 3600
        end
        local configured = type(cfg.manualExpiry) == 'string' and cfg.manualExpiry:match('^%s*(.-)%s*$') or cfg.manualExpiry
        local expiry = parse(configured)
        local skew = cfg.clockSkew or 120
        if configured ~= nil and configured ~= '' and not expiry then
            blockedMessage, blockedPhase = 'Invalid local expiry date. Use YYYY-MM-DD HH:MM:SS.', 'error'
        end
        local function block(message, phase)
            if not blockedMessage then blockedMessage, blockedPhase = message, phase end
            return false, blockedMessage, blockedPhase
        end
        function E.Status() return not blockedMessage, blockedMessage, blockedPhase end
        function E.MarkTampered() return block(tamperText, 'tampered') end
        function E.GetExpiry() return expiry end
        function E.Accept(server, now, world, phone, rtt)
            if blockedMessage then return E.Status() end
            if not finite(server) or not finite(now) or now < 0 or world == nil
                or not finite(rtt) or rtt < 0 or not finite(phone) then
                return block('Clock verification unavailable.', 'error')
            end
            if math.abs(phone - server) > skew + rtt then return E.MarkTampered() end
            if expiry and server + rtt >= expiry then return block(expiredText, 'expired') end
            return true
        end
        return E
    end

    local CreateAuth = function(P, cfg, deps)
        local A = {}
        licenseScope=P.md5(cfg.url.."\0"..cfg.game.."\0"..cfg.secret)
        local phase, message = 'locked', 'Enter your key to sign in.'
        local allowed, pending, generation = false, nil, 0
        local expiresAt
        local lastRequestLatencyMs, lastResponseTime, lastResponseWorld
        local startFn, stopFn, payloadStarted, restartRequired
        local localExpiry = deps.localExpiry
        do
            local stored = loadSession()
            if stored then
                allowed = true; expiresAt = stored.expiresAt
                phase, message = 'active', 'Session restored'
            end
        end
        if localExpiry then
            local ok, text, state = localExpiry.Status()
            if not ok then message, phase = text, state end
        end
        local function finite(n) return type(n) == 'number' and n == n and n ~= math.huge and n ~= -math.huge end
        local function readClock()
            local ok, n, w = pcall(deps.clock)
            if ok and finite(n) and n >= 0 and w ~= nil then return n, w end
        end
        local function notify(text, state)
            message, phase = text, state
            if type(deps.status) == 'function' then pcall(deps.status, text, state) end
        end
        local function stopPayload()
            if payloadStarted then
                payloadStarted = false
                local ok, accepted = pcall(stopFn)
                if not ok or accepted == false then restartRequired = true end
            end
        end
        local function revoke(text, state)
            generation = generation + 1
            allowed, pending, expiresAt = false, nil, nil
            lastRequestLatencyMs, lastResponseTime, lastResponseWorld = nil, nil, nil
            stopPayload()
            local localDenied = false
            if localExpiry then
                local ok, localText, localPhase = localExpiry.Status()
                if not ok then text, state, localDenied = localText, localPhase, true end
            end
            notify(restartRequired and not localDenied
                and 'Restart required: payload cleanup failed.' or text, state or 'error')
        end
        local function startPayload()
            if payloadStarted or not startFn then return true end
            payloadStarted = true
            local before = generation
            local ok, accepted = pcall(startFn)
            if not ok or accepted == false then
                restartRequired = true
                revoke('Restart required: offline script startup failed.', 'error')
                return false
            end
            return generation == before and allowed
        end
        local function denyReason(reason)
            if type(reason) ~= 'string' then return 'Expired' end
            local lower = reason:sub(1, 120):lower():gsub('[_%s%-]+', ' ')
            if lower == 'max devices' or lower == 'maximum devices'
                or lower == 'max devices reached' then return 'Max Devices' end
            local clean = reason
            for _, field in ipairs({'key', 'serial'}) do
                if pending and type(pending[field]) == 'string' and #pending[field] > 0 then
                    local needle = pending[field]:gsub('([^%w])', '%%%1')
                    clean = clean:gsub(needle, '[' .. field .. ']')
                end
            end
            if type(cfg.secret) == 'string' and #cfg.secret > 0 then
                clean = clean:gsub(cfg.secret:gsub('([^%w])', '%%%1'), '[credential]')
            end
            clean = clean:gsub('[%c]', ' '):sub(1, 120)
            return clean == '' and 'Expired' or ('Expired: ' .. clean)
        end
        local function configuredExpiry(result)
            if cfg.expiryPath == nil then return nil, true end
            if type(cfg.expiryPath) ~= 'table' or #cfg.expiryPath == 0 then return nil, false end
            local v = result
            for _, name in ipairs(cfg.expiryPath) do
                if type(v) ~= 'table' then return nil, false end
                v = rawget(v, name)
            end
            return v, finite(v) and v > 0 and v % 1 == 0
        end
        local function begin(key)
            if restartRequired or pending then return false end
            if localExpiry then
                local ok, text, state = localExpiry.Status()
                if not ok then revoke(text, state); return false end
            end
            if type(key) ~= 'string' then key = '' end
            key = key:match('^%s*(.-)%s*$')
            if #key == 0 or #key > 512 then
                revoke('Expired: enter a valid key.', 'denied'); return false
            end
            local now, world = readClock()
            if not now then
                revoke('Phone clock unavailable. Please try again.', 'error'); return false
            end
            local okSerial, serial = pcall(deps.serial, key)
            if not okSerial or type(serial) ~= 'string' or #serial == 0 or #serial > 512 then
                local failure=tostring(serial)
                local text='Device identifier unavailable.'
                if not okSerial and failure:find('DEVICE_CACHE_CONFLICT',1,true) then
                    text='Saved device records conflict. Restore the registered device backup.'
                elseif not okSerial and failure:find('DEVICE_CACHE_RECOVERY_REQUIRED',1,true) then
                    text='Saved device data could not be recovered. Check storage or restore its backup.'
                elseif not okSerial and failure:find('DEVICE_CACHE_SAVE_FAILED',1,true) then
                    text='Device cache could not be saved. Check game storage access.'
                end
                revoke(text,'error');return false
            end
            generation = generation + 1
            local requestId = generation
            pending = {id = requestId, key = key, serial = serial,
                       started = now, world = world, deadline = now + cfg.timeout}
            notify('Signing in...', 'pending')
            if not pending or pending.id ~= requestId or generation ~= requestId then return false end
            local body = 'game=' .. P.form_encode(cfg.game)
                .. '&user_key=' .. P.form_encode(key)
                .. '&serial=' .. P.form_encode(serial)
            local function received(success, raw)
                if not pending or pending.id ~= requestId or generation ~= requestId then return end
                local current, worldNow = readClock()
                if not current or worldNow ~= pending.world or current < pending.started
                    or current >= pending.deadline then
                    revoke('Request expired. Please sign in again.', 'error'); return
                end
                if success ~= true or type(raw) ~= 'string' or #raw == 0 or #raw > 32768 then
                    revoke('Connection failed. Please try again.', 'error'); return
                end
                local ok, result = pcall(deps.decode, raw)
                if not ok or type(result) ~= 'table' then
                    revoke('Invalid server response.', 'error'); return
                end
                if result.status ~= true then revoke(denyReason(result.reason), 'denied'); return end
                local data = result.data
                if type(data) ~= 'table' or type(data.token) ~= 'string' or #data.token ~= 32
                    or not data.token:match('^[%x]+$') or not finite(data.rng) or data.rng % 1 ~= 0 then
                    revoke('Incomplete server response.', 'error'); return
                end
                local expected = P.md5(cfg.game .. '-' .. key .. '-' .. serial .. '-' .. cfg.secret)
                if not P.constant_time_equal(data.token:lower(), expected) then
                    revoke('Server token verification failed.', 'denied'); return
                end
                local okWall, wall = pcall(deps.wall)
                if not okWall or not finite(wall) then
                    revoke('Phone clock unavailable.', 'error'); return
                end
                if localExpiry then
                    local accepted, text, state = localExpiry.Accept(
                        data.rng, current, worldNow, wall, current - pending.started)
                    if not accepted then revoke(text, state); return end
                elseif math.abs(wall - data.rng) > cfg.clockSkew then
                    revoke('Phone/server clock mismatch. Check automatic time.', 'error'); return
                end
                local expiry, validExpiry = configuredExpiry(result)
                if not validExpiry then
                    revoke('Configured server expiry field is missing or invalid.', 'error'); return
                end
                if expiry and expiry - data.rng - (current - pending.started) <= 0 then
                    revoke('Expired', 'denied'); return
                end
                local fixedExpiry = localExpiry and localExpiry.GetExpiry()
                if fixedExpiry then expiry = math.min(expiry or fixedExpiry, fixedExpiry) end
                lastRequestLatencyMs = (current - pending.started) * 1000
                lastResponseTime, lastResponseWorld = current, worldNow
                pending = nil
                allowed, expiresAt = true, expiry
                saveSession(expiresAt)
                if not startPayload() then return end
                notify('Login successful.', 'active')
            end
            local ok, accepted = pcall(deps.post, cfg.url,
                {['Content-Type'] = 'application/x-www-form-urlencoded'},
                body, received, cfg.timeout)
            if not ok or accepted == false then
                revoke('HTTP request could not start.', 'error'); return false
            end
            return true
        end
        function A.Login(key) if allowed then return false end; return begin(key) end
        function A.Tick()
            if not pending then return end
            local now, world = readClock()
            if not now or world ~= pending.world or now < pending.started then
                revoke('Login clock unavailable. Please try again.', 'locked'); return
            end
            if now >= pending.deadline then
                revoke('Request timed out. Please try again.', 'error')
            end
        end
        function A.IsAuthorized()
            if allowed and not restartRequired then return true end
            local stored = loadSession()
            if stored and not restartRequired then
                allowed = true; expiresAt = stored.expiresAt; return true
            end
            return false
        end
        function A.Logout() clearSession(); revoke('Expired: signed out.', 'locked') end
        function A.FailClosed(text, requiresRestart)
            if requiresRestart == true then restartRequired = true end
            revoke(text or 'Online access unavailable.', 'error')
        end
        function A.ReportClockTampering()
            if localExpiry then localExpiry.MarkTampered() end
            revoke("Don't be over smart", 'tampered')
        end
        function A.Bind(onStart, onStop)
            if type(onStart) ~= 'function' or type(onStop) ~= 'function' then
                return false, 'START_AND_STOP_REQUIRED'
            end
            if startFn and (startFn ~= onStart or stopFn ~= onStop) then return false, 'ALREADY_BOUND' end
            startFn, stopFn = onStart, onStop
            if A.IsAuthorized() then return startPayload() end
            return true
        end
        function A.Unbind()
            revoke('Offline script disconnected.', 'locked')
            startFn, stopFn = nil, nil
        end
        function A.GetRemainingSeconds() return nil end
        function A.GetState()
            local authorized = A.IsAuthorized()
            local sample, age
            if authorized and lastRequestLatencyMs ~= nil then
                local now, world = readClock()
                if now and world == lastResponseWorld and now >= lastResponseTime then
                    sample, age = lastRequestLatencyMs, now - lastResponseTime
                end
            end
            return {
                phase = phase, message = message, authorized = authorized,
                sessionAuthorized = authorized, expiresAt = expiresAt,
                accessPolicy = "game_session", expiryCheckPolicy = "login_only",
                periodicRecheck = false, pending = pending ~= nil,
                linked = startFn ~= nil, restartRequired = restartRequired == true,
                lastRequestLatencyMs = sample, lastRequestLatencyAgeSeconds = age,
                latencyScope = "license_http_round_trip"
            }
        end
        return A
    end

    local Core = {Primitives = Primitives, createExpiry = CreateLocalExpiry}
    function Core.new(config, dependencies)
        assert(type(config) == 'table' and type(dependencies) == 'table',
            'License configuration and dependencies required')
        local deps = {}
        for key, value in pairs(dependencies) do deps[key] = value end
        if deps.localExpiry == nil then deps.localExpiry = CreateLocalExpiry(config) end
        return CreateAuth(Primitives, config, deps)
    end
    return Core
end)()

local UI={Version="LunarUI.V9.NativeGradient.2"}
local function member(o,k)
    if o==nil then return nil end
    local ok,v=pcall(function() return o[k] end);if ok then return v end
end
local function valid(o)
    if o==nil then return false end
    local ok,v=pcall(slua.isValid,o);return ok and v==true
end
local vectorClass=rawget(_G,"FVector2D") or import("Vector2D")
local colorClass=rawget(_G,"FLinearColor") or import("LinearColor")
local function vector(x,y) return vectorClass(x,y) end
local function color(r,g,b,a)
    local function linear(v) v=v/255;if v<=0.04045 then return v/12.92 end;return ((v+0.055)/1.055)^2.4 end
    return colorClass(linear(r),linear(g),linear(b),a or 1)
end
local function visibility(w,v)
    local fn=member(w,"SetWidgetVisibility") or member(w,"SetVisibility")
    assert(type(fn)=="function","UI_VISIBILITY_UNAVAILABLE");fn(w,v)
end
local function parent()
    local ok,t=pcall(require,"GameLua.Mod.BaseMod.Common.UI.InGameUITools")
    if not ok or type(member(t,"GetMainControlBaseUI"))~="function" then return end
    local found,root=pcall(t.GetMainControlBaseUI);if not found or not valid(root) then return end
    local p=member(root,"CanvasPanel_0");if not valid(p) then p=member(root,"CanvasPanel_42") end
    if valid(p) then return p end
end
local function destroy(d)
    if not d then return end
    d.Visible=false
    if d.Event and d.Handle~=nil then pcall(function() d.Event:Remove(d.Handle) end) end
    if valid(d.Container) then pcall(function() d.Container:RemoveFromParent() end) end
    d.Submit=nil;d.Event=nil;d.Handle=nil;d.Container=nil;d.Parent=nil
    d.Input=nil;d.Button=nil;d.Status=nil;d.Title=nil;d.Detail=nil;d.Hint=nil;d.Design=nil;d.Cache=nil
end
function UI.Build(kind,key,status,submit)
    local p=parent();if not p then return nil,"UI_NOT_READY" end
    local enums=UEnums.ESlateVisibility
    local passive=enums.SelfHitTestInvisible
    if enums.Visible==nil or passive==nil then return nil,"UI_ENUM_UNAVAILABLE" end
    local welcome=kind=="welcome"
    local W,H=welcome and 600 or 500,welcome and 276 or 248
    local scale=welcome and 0.8 or 1
    pcall(function()
        local v=p:GetCachedGeometry():GetLocalSize()
        if v.X>24 and v.Y>24 then scale=math.min(scale,(v.X-24)/W,(v.Y-24)/H) end
    end)
    local d={Parent=p,Visible=false,Submit=submit,Scale=scale}
    local ok,buildError=pcall(function()
        local function make(class,outer)
            local w=CGame:NewObjectFromPath("/Script/UMG."..class,outer)
            assert(valid(w),"UI_WIDGET_UNAVAILABLE");return w
        end
        d.Container=make("CanvasPanel",p)
        local design=make("CanvasPanel",d.Container);d.Design=design
        local artRoot=design
        local canCache,cache=pcall(make,"InvalidationBox",d.Container)
        if canCache and valid(cache) and type(member(cache,"SetCanCache"))=="function" then
            local attached=pcall(function()cache:AddChild(design);cache:SetCanCache(true);visibility(cache,passive)end)
            if attached then artRoot=cache;d.Cache=cache end
        end
        local artSlot=d.Container:AddChildToCanvas(artRoot)
        artSlot:SetAutoSize(false);artSlot:SetPosition(vector(0,0));artSlot:SetSize(vector(W,H));artSlot:SetZOrder(1)
        visibility(design,passive)
        local function add(w,x,y,ww,hh,z,dynamic)
            local slot=(dynamic and d.Container or design):AddChildToCanvas(w)
            slot:SetAutoSize(false);slot:SetPosition(vector(x,y));slot:SetSize(vector(ww,hh));slot:SetZOrder(z)
            return slot
        end
        local artwork={}
        local function drawRect(x,y,ww,hh,c,z,opacity)
            local w=make("Border",d.Container)
            w:SetBrushColor(colorClass(c.R,c.G,c.B,opacity or .5));visibility(w,passive)
            add(w,x,y,ww,hh,z);return w
        end
        local function rect(x,y,ww,hh,c,z,opacity)
            artwork[#artwork+1]={X=x,Y=y,W=ww,H=hh,C=c,Z=z,A=opacity or .5,Order=#artwork+1}
        end
        local function renderArt()
            table.sort(artwork,function(a,b)
                if a.Z==b.Z then return a.Order>b.Order end
                return a.Z>b.Z
            end)
            local covered={}
            local function put(out,x,y,w,h)
                if w>.00001 and h>.00001 then out[#out+1]={X=x,Y=y,W=w,H=h} end
            end
            for _,shape in ipairs(artwork) do
                local pieces={{X=shape.X,Y=shape.Y,W=shape.W,H=shape.H}}
                for _,cover in ipairs(covered) do
                    local nextPieces={}
                    for _,piece in ipairs(pieces) do
                        local x1=math.max(piece.X,cover.X);local y1=math.max(piece.Y,cover.Y)
                        local x2=math.min(piece.X+piece.W,cover.X+cover.W)
                        local y2=math.min(piece.Y+piece.H,cover.Y+cover.H)
                        if x2<=x1 or y2<=y1 then nextPieces[#nextPieces+1]=piece
                        else
                            put(nextPieces,piece.X,piece.Y,piece.W,y1-piece.Y)
                            put(nextPieces,piece.X,y2,piece.W,piece.Y+piece.H-y2)
                            put(nextPieces,piece.X,y1,x1-piece.X,y2-y1)
                            put(nextPieces,x2,y1,piece.X+piece.W-x2,y2-y1)
                        end
                    end
                    pieces=nextPieces;if #pieces==0 then break end
                end
                local changed=true
                while changed do
                    changed=false
                    for i=1,#pieces do
                        local a=pieces[i]
                        for j=i+1,#pieces do
                            local b=pieces[j]
                            local vertical=math.abs(a.X-b.X)<.00001 and math.abs(a.W-b.W)<.00001
                                and (math.abs(a.Y+a.H-b.Y)<.00001 or math.abs(b.Y+b.H-a.Y)<.00001)
                            local horizontal=math.abs(a.Y-b.Y)<.00001 and math.abs(a.H-b.H)<.00001
                                and (math.abs(a.X+a.W-b.X)<.00001 or math.abs(b.X+b.W-a.X)<.00001)
                            if vertical or horizontal then
                                local x,y=math.min(a.X,b.X),math.min(a.Y,b.Y)
                                a.W=math.max(a.X+a.W,b.X+b.W)-x
                                a.H=math.max(a.Y+a.H,b.Y+b.H)-y;a.X=x;a.Y=y
                                table.remove(pieces,j);changed=true;break
                            end
                        end
                        if changed then break end
                    end
                end
                for _,piece in ipairs(pieces) do
                    drawRect(piece.X,piece.Y,piece.W,piece.H,shape.C,shape.Z,shape.A)
                end
                covered[#covered+1]=shape
            end
            artwork=nil
        end
        local function sample(stops,t,opacity)
            t=math.max(0,math.min(1,t));local a,b,u
            if t<=.5 then a,b,u=stops[1],stops[2],t*2 else a,b,u=stops[2],stops[3],(t-.5)*2 end
            return color(a[1]+(b[1]-a[1])*u,a[2]+(b[2]-a[2])*u,a[3]+(b[3]-a[3])*u,opacity)
        end
        local function panel(x,y,ww,hh,cut,stops,z,columns,opacity)
            columns=math.min(columns,12)
            for i=0,columns-1 do
                local a=ww*i/columns;local b=ww*(i+1)/columns
                local inset=math.max(0,cut-math.min(a,ww-b))
                rect(x+a,y+inset,b-a,hh-inset*2,sample(stops,(i+.5)/columns,opacity),z,opacity)
            end
        end
        local function rail(x,y,ww,hh,stops,z,columns)
            columns=math.min(columns,12)
            for i=0,columns-1 do
                rect(x+ww*i/columns,y,ww/columns,hh,sample(stops,(i+.5)/columns),z)
            end
        end
        local function line(ax,ay,bx,by,th,c,z)
            local dx,dy=bx-ax,by-ay
            local len=math.sqrt(dx*dx+dy*dy)
            if len<=0 then return end
            local angle
            if dx==0 then angle=dy>=0 and 90 or -90
            else angle=math.atan(dy/dx)*180/math.pi;if dx<0 then angle=angle+180 end end
            local w=drawRect((ax+bx-len)/2,(ay+by-th)/2,len,th,c,z,z>=7 and 1 or .5)
            w:SetRenderTransformPivot(vector(.5,.5));w:SetRenderAngle(angle)
        end
        local slate=import("SlateColor")
        local fontObject
        if slua and type(slua.loadObject)=="function" then
            local loaded,obj=pcall(slua.loadObject,"/Engine/EngineFonts/Roboto.Roboto")
            if loaded and valid(obj) then fontObject=obj end
        end
        local function style(w,size,c,bold)
            local font=member(w,"Font")
            if font then
                if type(font)=="table" then local copy={};for k,v in pairs(font) do copy[k]=v end;font=copy end
                font.Size=size
                if fontObject then font.FontObject=fontObject;font.TypefaceFontName=bold and "Bold" or "Regular" end
                if font.OutlineSettings then
                    local outline=font.OutlineSettings
                    if type(outline)=="table" then local copy={};for k,v in pairs(outline) do copy[k]=v end;outline=copy end
                    outline.OutlineSize=0;font.OutlineSettings=outline
                end
                w:SetFont(font)
            end
            w:SetColorAndOpacity(slate(c))
            pcall(function()w:SetShadowOffset(vector(0,0));w:SetShadowColorAndOpacity(color(0,0,0,0))end)
            pcall(function() w:SetAutoWrapText(true) end)
        end
        local function text(value,x,y,ww,hh,size,c,z,bold,center,dynamic)
            local w=make("TextBlock",d.Container);w:SetText(value);style(w,size,c,bold)
            visibility(w,passive);add(w,x,y,ww,hh,z,dynamic)
            if center then pcall(function() w:SetJustification(1) end) end
            return w
        end
        local frame={{235,43,67},{132,80,46},{21,212,120}}
        local bright={{255,150,159},{241,212,180},{149,255,197}}
        local edge={{124,15,35},{65,51,28},{6,91,48}}
        local body={{255,162,154},{255,239,197},{139,239,176}}
        local header={{141,20,43},{76,48,38},{7,95,53}}
        local gold={{188,108,59},{242,219,164},{114,179,105}}
        local white=color(255,255,255)
        local forest=color(10,48,26)
        local burgundy=color(86,20,35)
        panel(6,6,W-12,H-12,10,body,2,24,.5)
        rail(13,0,W-26,6,frame,3,24)
        rail(13,H-6,W-26,6,frame,3,24)
        rect(0,13,6,H-26,color(235,43,67),3)
        rect(W-6,13,6,H-26,color(21,212,120),3)
        rail(13,1,W-26,1.5,bright,3,24)
        rail(13,H-3,W-26,1.5,edge,3,24)
        rect(1,13,1.5,H-26,color(255,141,154),3)
        rect(W-3,13,1.5,H-26,color(142,255,193),3)
        for _,s in ipairs({{1,13,13,1},{1,H-13,13,H-1}}) do line(s[1],s[2],s[3],s[4],2,color(255,159,166),3) end
        for _,s in ipairs({{W-13,1,W-1,13},{W-13,H-1,W-1,H-13}}) do line(s[1],s[2],s[3],s[4],2,color(155,255,200),3) end
        panel(10,10,W-20,65,16,gold,4,24,1)
        panel(13,13,W-26,59,14,header,5,32,1)
        if welcome then
            d.Title=text("Welcome to YOLLO all-in-one ESP PAKS",24,22,W-48,42,19,white,7,true,true)
            local pw=math.min(340,W-72);local px=(W-pw)/2
            panel(px,99,pw,51,12,gold,4,16)
            panel(px+3,102,pw-6,45,10,{{179,29,52},{231,73,87},{178,26,47}},5,20)
            d.Detail=text("Kill limit 10-15",px+16,109,pw-32,34,23,white,7,true,true)
            d.Hint=text("Play smart and avoid report",30,165,W-60,32,17,forest,7,true,true)
        else
            d.Title=text("YOLLO all-in-one ESP PAKS",22,15,W-44,31,24,white,7,true,true)
            text("LOGIN",22,45,W-44,21,12,white,7,true,true)
            line(W/2-118,56,W/2-47,56,1,color(251,244,228),7)
            line(W/2+47,56,W/2+118,56,1,color(251,244,228),7)
            text("LOGIN KEY",22,82,W-44,20,13,burgundy,7,true,false)
            rail(27,104,W-54,2,gold,4,24)
            rail(27,143,W-54,2,gold,4,24)
            rect(20,111,2,27,color(188,108,59),4)
            rect(W-22,111,2,27,color(114,179,105),4)
            line(20,111,27,104,2,color(242,219,164),4)
            line(W-27,104,W-20,111,2,color(242,219,164),4)
            line(20,138,27,145,2,color(242,219,164),4)
            line(W-27,145,W-20,138,2,color(242,219,164),4)
            d.Input=make("EditableTextBox",d.Container)
            d.Input:SetText(key or "")
            local fg=forest;local bg=color(255,244,216,0)
            local inputStyle=member(d.Input,"WidgetStyle")
            if inputStyle then
                if type(inputStyle)=="table" then local copy={};for k,v in pairs(inputStyle) do copy[k]=v end;inputStyle=copy end
                local inputFont=member(inputStyle,"Font")
                if inputFont then
                    if type(inputFont)=="table" then local copy={};for k,v in pairs(inputFont) do copy[k]=v end;inputFont=copy end
                    inputFont.Size=17
                    if fontObject then inputFont.FontObject=fontObject;inputFont.TypefaceFontName="Regular" end
                    inputStyle.Font=inputFont
                end
                inputStyle.ForegroundColor=slate(fg);inputStyle.ReadOnlyForegroundColor=slate(fg)
                for _,name in ipairs({"BackgroundImageNormal","BackgroundImageHovered","BackgroundImageFocused","BackgroundImageReadOnly"}) do
                    local brush=member(inputStyle,name)
                    if brush then
                        if type(brush)=="table" then local copy={};for k,v in pairs(brush) do copy[k]=v end;brush=copy end
                        brush.TintColor=slate(bg);inputStyle[name]=brush
                    end
                end
                d.Input.WidgetStyle=inputStyle
            else
                local inputFont=member(d.Input,"Font")
                if inputFont then
                    if type(inputFont)=="table" then local copy={};for k,v in pairs(inputFont) do copy[k]=v end;inputFont=copy end
                    inputFont.Size=17;d.Input.Font=inputFont
                end
                d.Input.ForegroundColor=fg;d.Input.BackgroundColor=bg
            end
            local setForeground=member(d.Input,"SetForegroundColor")
            if type(setForeground)=="function" then setForeground(d.Input,fg) end
            pcall(function() d.Input:SetHintText("Enter your key") end)
            visibility(d.Input,enums.Visible);add(d.Input,23,107,W-46,35,8,true)
            d.Hint=text("Your key is saved automatically",22,149,W-44,19,11,burgundy,7,false,false)
            d.Status=text(status or "Enter your key",22,170,W-44,23,11,burgundy,8,false,false,true)
        end
        local button=make("Button",d.Container);d.Button=button
        local by=welcome and 212 or 201;local bh=welcome and 42 or 34
        local bw=welcome and 202 or 190;local bx=(W-bw)/2
        panel(bx-4,by-3,bw+8,bh+6,9,gold,4,16)
        panel(bx,by,bw,bh,8,{{0,112,51},{1,149,68},{0,99,46}},5,16)
        pcall(function() button:SetBackgroundColor(color(255,255,255,0)) end)
        visibility(button,enums.Visible)
        local label=make("TextBlock",button);label:SetText("OK");style(label,17,white,true);visibility(label,passive)
        local labelSlot=button:AddChild(label)
        pcall(function() labelSlot:SetHorizontalAlignment(2);labelSlot:SetVerticalAlignment(2) end)
        add(button,bx,by,bw,bh,9,true)
        d.Event=button.OnClicked
        d.Handle=d.Event:Add(function()
            if not d.Visible or d.Busy then return end
            if welcome then
                destroy(d);d.Dismissed=true
                local l=_G.LunarLoginRuntime;if l and l.WelcomeUI==d then l.WelcomeUI=nil end
                return
            end
            local okRead,k=pcall(function() return d.Input:GetText() end)
            if not okRead or type(k)~="string" then return end
            k=k:match("^%s*(.-)%s*$")
            if #k==0 or #k>512 then d.Status:SetText("Enter a valid key");return end
            if d.Submit then d.Submit(k) end
        end)
        renderArt()
        local slot=p:AddChildToCanvas(d.Container);slot:SetAutoSize(false);slot:SetSize(vector(W,H));slot:SetZOrder(9200)
        local anchors=slot:GetAnchors();anchors.Minimum=vector(.5,.5);anchors.Maximum=vector(.5,.5)
        slot:SetAnchors(anchors);slot:SetAlignment(vector(.5,.5));slot:SetPosition(vector(0,0))
        d.Container:SetRenderTransformPivot(vector(.5,.5));d.Container:SetRenderScale(vector(scale,scale))
        visibility(d.Container,passive)
    end)
    if not ok then UI.LastBuildError=tostring(buildError);destroy(d);return nil,"UI_BUILD_UNAVAILABLE" end
    UI.LastBuildError=nil
    d.Visible=true;return d
end
_G.LunarUIAssetCache=nil

-- ============================================================================
-- LUNAR LOGIN RUNTIME
-- ============================================================================
local current=_G.LunarLoginRuntime
local expectedScope=MasterLicenseCore.Primitives.md5(MasterLicenseConfig.url.."\0"..MasterLicenseConfig.game.."\0"..MasterLicenseConfig.secret)
if not current or current.Scope~=expectedScope then
    if current and current.DestroyUI then current.DestroyUI() end
    local L={Authorized=false,Pending=false,NeedsUpdate=true,WelcomeShown=false,
        Key="",Seed="",Scope=expectedScope,StorageVersion=1,Status="Enter your key",Diagnostics={HTTP=0,DeviceReads=0}}
    _G.LunarLoginRuntime=L
    L.UIFactory=UI
    
    local paths = {"GFEyollo_LOGIN_V7_settings.lua"}
    
    local function loginPath(featurePath)
        if type(featurePath)~="string" then return nil end
        local prefix=featurePath:match("^(.*[/\\])[^/\\]+$")
        return (prefix or "").."GFEyollo_LOGIN_V7_settings.lua"
    end
    local function identityPath(path)
        return path:gsub("GFEyollo_LOGIN_V7_settings%.lua$","GFEyollo_DEVICE_V1_settings.lua")
    end
    local function hex(s) return (s:gsub('.',function(c) return string.format('%02x',string.byte(c)) end)) end
    local function unhex(s)
        if type(s)~="string" or #s>1024 or #s%2~=0 or s:find('[^%x]') then return nil end
        return (s:gsub('..',function(v) return string.char(tonumber(v,16)) end))
    end
    local function digest(key,seed)
        return MasterLicenseCore.Primitives.md5("LUNAR-DEVICE-1\0"..L.Scope.."\0"..key.."\0"..seed)
    end
    
    local function readRecord(path,identity)
        if not (io and type(io.open)=="function") then return nil,"unreadable" end
        local ok,file,reason,code=pcall(io.open,path,"r")
        if not ok then return nil,"unreadable" end
        if not file then return nil,"missing" end
        local good,data=pcall(function() return file:read(4097) end)
        pcall(function() file:close() end)
        if not good or type(data)~="string" then return nil,"unreadable" end
        if #data>4096 then return nil,"invalid" end
        local scope=data:match('%f[%w_]Scope%s*=%s*"([%x]+)"')
        if scope and scope~=L.Scope then return nil,"other_scope" end
        if scope~=L.Scope then return nil,"invalid" end
        local key=unhex(data:match('%f[%w_]KeyHex%s*=%s*"([^"]*)"'))
        local seed=unhex(data:match('%f[%w_]SeedHex%s*=%s*"([^"]*)"'))
        if key==nil or seed==nil or #seed==0 or #seed>512 then return nil,"invalid" end
        local check=data:match('%f[%w_]Check%s*=%s*"([%x]+)"')
        local version=data:match('%f[%w_]Version%s*=%s*(%d+)')
        if identity or check or version then
            if version~="1" or check~=digest(key,seed) then return nil,"invalid" end
        end
        return {Key=key,Seed=seed,Path=path,Identity=identity,Checked=version=="1"},"valid"
    end
    
    local function candidates()
        local list,seen={},{}
        local function add(path)
            if type(path)=="string" and not seen[path] then seen[path]=true;list[#list+1]=path end
        end
        add(L.Path);add(L.PreferredPath)
        for _,path in ipairs(paths) do add(path) end
        return list
    end
    
    local function recover()
        if L.IdentityPinned then return true end
        local identities,legacy,issues={},{},{}
        local function collect(base,path,identity)
            local record,state=readRecord(path,identity)
            if record then
                record.Base=base
                local list=identity and identities or legacy;list[#list+1]=record
            elseif state=="invalid" or (state=="unreadable" and base==L.PreferredPath) then
                issues[#issues+1]=state
            end
        end
        for _,base in ipairs(candidates()) do
            local device=identityPath(base)
            collect(base,device,true);collect(base,device..".bak",true)
            collect(base,base,false);collect(base,base..".bak",false)
        end
        local list=#identities>0 and identities or legacy
        local first=list[1]
        if first then
            for _,record in ipairs(list) do
                if record.Seed~=first.Seed then
                    L.IdentityError="DEVICE_CACHE_CONFLICT";L.Diagnostics.Identity="conflict";return false
                end
            end
            L.Seed=first.Seed;L.Key=first.Key;L.Path=first.Base
            if L.Key=="" then
                for _,record in ipairs(list) do
                    if record.Key~="" then L.Key=record.Key;break end
                end
            end
            if L.Key=="" then
                for _,record in ipairs(legacy) do
                    if record.Seed==L.Seed and record.Key~="" then L.Key=record.Key;break end
                end
            end
            L.IdentityPinned=true;L.IdentityPersisted=true;L.HasIdentityRecord=first.Identity
            L.IdentityError=nil;L.Dirty=true
            L.Diagnostics.Identity=first.Identity and "restored" or "legacy_migration"
            return true
        end
        if #issues>0 then
            L.IdentityError="DEVICE_CACHE_RECOVERY_REQUIRED";L.Diagnostics.Identity="recovery_required";return false
        end
        L.IdentityError=nil;L.Diagnostics.Identity="new_install";return true
    end

    local function payload(key,seed)
        return 'return { Version = 1, Scope = "'..L.Scope..'", KeyHex = "'..hex(key)
            ..'", SeedHex = "'..hex(seed)..'", Check = "'..digest(key,seed)..'" }'
    end
    
    L.Save=function()
        if L.Seed=="" or L.IdentityError then return false end
        local key=L.AttemptKey or L.Key
        local data=payload(key,L.Seed)
        for _,base in ipairs(candidates()) do
            local device=identityPath(base)
            local f=io.open(device,"w")
            if f then f:write(data);f:close()
                L.Path=base;L.Key=key;L.IdentityPinned=true;L.IdentityPersisted=true
                L.Dirty=false
                return true
            end
        end
        L.Dirty=true;L.SaveError="Device cache could not be verified";L.Diagnostics.Identity="save_failed"
        return false
    end
    
    L.BindSettingsPath=function(featurePath)
        L.PreferredPath=loginPath(featurePath)
        if not L.IdentityPinned then recover() end
        if L.Seed~="" and not L.IdentityError and (L.Dirty or not L.IdentityPersisted) then L.Save() end
    end

    L.EnsureIdentity=function()
        if not L.IdentityPinned then
            L.Seed=""
            assert(recover(),L.IdentityError or "DEVICE_CACHE_RECOVERY_REQUIRED")
        end
        if L.Seed=="" then
            L.Diagnostics.DeviceReads=L.Diagnostics.DeviceReads+1
            local id=Client.GetPhoneDeviceID()
            assert(type(id)=="string" and #id>0 and #id<=512,"DEVICE_ID_UNAVAILABLE")
            L.Seed=id
        end
        local saved=L.Save()
        assert(saved or L.IdentityPersisted,"DEVICE_CACHE_SAVE_FAILED")
    end

    recover()
    L.DestroyUI=function() destroy(L.LoginUI);destroy(L.WelcomeUI);L.LoginUI=nil;L.WelcomeUI=nil end
    local function wake()
        local f=_G.LunarFeatures;if f and f.Wake and not f.Token.Stopped then f.Wake() end
    end
    L.Core=MasterLicenseCore
    L.Auth=MasterLicenseCore.new(MasterLicenseConfig,{
        clock=function() local t=os.time();return t,L.Scope end,
        wall=function() return os.time() end,
        serial=function(key)
            L.EnsureIdentity()
            return MasterLicenseCore.Primitives.name_uuid('MASTER-LUA-V1\0'..key..'\0'..L.Seed)
        end,
        decode=function(raw) local json=require("common.json_util");return json.decode(raw) end,
        post=function(url,headers,body,callback,timeout)
            local http=ModuleManager.GetModule(ModuleManager.CommonModuleConfig.http_manager)
            L.Diagnostics.HTTP=L.Diagnostics.HTTP+1
            return http:Post(url,headers,body,nil,callback,timeout)
        end,
        status=function(message,phase)
            L.Status=message;L.Pending=phase=="pending"
            if phase=="active" then
                L.Authorized=true;L.Key=L.AttemptKey or L.Key;L.Save()
                destroy(L.LoginUI);L.LoginUI=nil
            else L.Authorized=false end
            L.NeedsUpdate=true
            local d=L.LoginUI
            if d then
                if d.StatusText~=message then d.Status:SetText(message);d.StatusText=message end
                if d.Busy~=L.Pending then
                    d.Busy=L.Pending
                    pcall(function() d.Input:SetIsEnabled(not L.Pending);d.Button:SetIsEnabled(not L.Pending) end)
                end
            end
            wake()
        end
    })
    L.Authorized=L.Auth.IsAuthorized()
    L.Login=function(key)
        if L.Authorized or L.Pending then return false end
        L.AttemptKey=type(key)=="string" and key:match("^%s*(.-)%s*$") or ""
        local ok,result=pcall(L.Auth.Login,L.AttemptKey)
        if not ok then L.Status="Login could not start";L.Pending=false;L.NeedsUpdate=true;wake();return false end
        return result
    end
    L.Logout=function()
        L.Auth.Logout();L.Authorized=false;L.DestroyUI();L.NeedsUpdate=true;wake()
    end

    -- [OPTIMIZED] Authorized ဖြစ်တာနဲ့ ချက်ချင်း return ပြန်မယ်။ UI လုံးဝ လိုက်မစစ်တော့ဘူး။
    -- Key တစ်ချက်ထည့်ပြီးရင် ဒီ function က အလုပ်မလုပ်တော့ပါဘူး။ (Smooth 100%)
    L.Update=function()
        if L.Authorized then
            if not L.WelcomeShown then
                local d=UI.Build("welcome")
                if d then L.WelcomeUI=d;L.WelcomeShown=true end
            end
            return -- ဒီနေရာမှာ ရပ်လိုက်တယ်။ အောက်ကို ဆက်မဆင်းတော့ဘူး။
        end

        if L.Pending then L.Auth.Tick() end
        if L.Dirty then
            if L.Save() then L.Dirty=false end
        end
        
        if L.LoginUI and not valid(L.LoginUI.Container) then
            destroy(L.LoginUI); L.LoginUI = nil
        end
        if not L.LoginUI then
            local now = os.time()
            if L.NextRebuildAt and now < L.NextRebuildAt then return end
            local p = parent()
            if not p then
                L.NextRebuildAt = now + 3
                return
            end
            local d = UI.Build("login", L.Key, L.Status, L.Login)
            if d then
                d.Busy=L.Pending;d.StatusText=L.Status;L.LoginUI=d
                L.NextRebuildAt = nil
                pcall(function() d.Input:SetIsEnabled(not L.Pending);d.Button:SetIsEnabled(not L.Pending) end)
            else
                L.NextRebuildAt = now + 3
            end
        end
    end
end

_G.MasterLicenseLogin=function(key) return _G.LunarLoginRuntime.Login(key) end
_G.MasterLicenseLogout=function() return _G.LunarLoginRuntime.Logout() end
_G.MasterLicenseStatus=function()
    local l=_G.LunarLoginRuntime
    return {authorized=l.Authorized,pending=l.Pending,message=l.Status,
        periodicRecheck=false,expiryCheckPolicy="login_only",saveOK=not l.Dirty,identityState=l.Diagnostics.Identity}
end

-- ============================================================================
-- LUNAR LICENSE STATE & GAME WRAPPERS
-- ============================================================================
local MasterLicenseState={instance=nil,error=nil,started=false,globalTickerId=nil}

do
    local function masterLicenseEnsureRuntime()
        return _G.LunarLoginRuntime
    end

    -- [OPTIMIZED] မင်းပြောတဲ့အတိုင်း TRIO3.lua ထဲမှာ StartBypass_VIP_v3 ကို ခေါ်ပြီးသားမို့ 
    -- ဒီနေရာကနေ လုံးဝ ဖျက်ပစ်လိုက်ပါတယ်။ (ထပ်ခေါ်ရင် ဂိမ်းထစ်စေတာမို့ပါ)
    local function masterLicenseTick(self)
        local instance = _G.LunarLoginRuntime
        if not instance then
            _G.__MASTER_LICENSE_AUTHORIZED=false
            return
        end
        
        -- Authorized ဖြစ်သွားရင် Tick လုပ်တာကို ရပ်မယ် (CPU မကုန်စေရအောင်)
        if instance.Authorized then
            _G.__MASTER_LICENSE_AUTHORIZED = true
            return
        end

        local ok,err=pcall(instance.Update)
        if not ok then
            MasterLicenseState.error=tostring(err):sub(1,240)
            _G.__MASTER_LICENSE_AUTHORIZED=false
            return
        end
        _G.__MASTER_LICENSE_AUTHORIZED=false
    end

    local function masterLicenseStart(self)
        local instance=masterLicenseEnsureRuntime()
        if not instance then return end
        pcall(masterLicenseTick,self)
        
        if MasterLicenseState.started then return end
        MasterLicenseState.started=true
    end

    local function masterLicenseStop(self)
        if not MasterLicenseState.started then return end
        MasterLicenseState.started=false
    end

    pcall(masterLicenseEnsureRuntime)

    pcall(function()
        local ticker=require("common.time_ticker")
        if ticker and type(ticker.AddTimerLoop)=="function"then
            MasterLicenseState.globalTickerId=ticker.AddTimerLoop(1.0,function()
                masterLicenseTick(nil)
            end,-1,1.0)
        else
            local function retryLoginTick()
                masterLicenseTick(nil)
                local t=require("common.time_ticker")
                if t and t.AddTimerOnce then t.AddTimerOnce(1.0,retryLoginTick)end
            end
            if ticker and ticker.AddTimerOnce then ticker.AddTimerOnce(1.0,retryLoginTick)end
        end
    end)

    local function masterLicenseWrapAfter(name,starter)
        local original=BRPlayerCharacterBase[name]
        if type(original)=='function'then
            BRPlayerCharacterBase[name]=function(self,...)
                local result=table.pack(original(self,...))
                pcall(starter,self)
                return table.unpack(result,1,result.n)
            end
        end
    end

    local function masterLicenseWrapBefore(name,stopper)
        local original=BRPlayerCharacterBase[name]
        if type(original)=='function'then
            BRPlayerCharacterBase[name]=function(self,...)
                pcall(stopper,self)
                return original(self,...)
            end
        end
    end

    masterLicenseWrapAfter('ReceiveBeginPlay',masterLicenseStart)
    masterLicenseWrapAfter('ReceivePossessed',masterLicenseStart)
    masterLicenseWrapBefore('ReceiveEndPlay',masterLicenseStop)
    masterLicenseWrapBefore('OnDestroyed',masterLicenseStop)

    if MasterLicenseState.instance and MasterLicenseState.instance.auth then
        pcall(function()
            MasterLicenseState.instance.auth:Bind(function()
                _G.__MASTER_LICENSE_AUTHORIZED = true
                return true
            end, function()
                _G.__MASTER_LICENSE_AUTHORIZED = false
                return true
            end)
        end)
    end
end

function BRPlayerCharacterBase:GetLoginStatus()
    local status={state='idle'}
    local l = _G.LunarLoginRuntime
    if l then
        status.authorized = l.Authorized
        status.pending = l.Pending
        status.message = l.Status
    end
    status.error=MasterLicenseState.error
    return status
end

function BRPlayerCharacterBase:SubmitESPKey(key)
    local l = _G.LunarLoginRuntime
    if not l then return false,'license_unavailable'end
    local ok,result,reason=pcall(l.Login,key)
    if not ok then
        _G.__MASTER_LICENSE_AUTHORIZED=false
        return false,'license_unavailable'
    end
    _G.__MASTER_LICENSE_AUTHORIZED = l.Authorized
    return result,reason
end

function BRPlayerCharacterBase:LogoutESP()
    _G.__MASTER_LICENSE_AUTHORIZED=false
    local l = _G.LunarLoginRuntime
    if not l then return false end
    return pcall(l.Logout)
end

local _pcall = pcall

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 1. CONFIGURATION
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local CONFIG = {
    WorkerUrl           = "https://yollo.koa472381.workers.dev/",
    ScreenshotPath      = "/screenshot",
    FeedbackChatId      = "@teamyollo3",
    FeedbackTitle       = "🔥 YOLLO all-in-one ESP PAKS auto feedback 💯",
    FeedbackFooter      = {
        "🤝 <b>join :</b> <b>@teamyollo3</b>",
        "💬 <b>owner:</b> <b>@GFEyollo</b>"
    },
    BrandName           = "YOLLO all-in-one ESP PAKS",
    Owner               = "@GFEyollo",
    Community           = "@teamyollo3",
    UserAgent           = "okhttp/4.12.0",
    SessionTokenHeader  = "X-Session-Token",
    Footer              = "🏆 Auto-Feedback Engine v1.0",
    ResizeScale         = 0.4,
    MetadataDelay       = 1.0,
    CaptureTimeoutSec   = 15,   -- safety: force-reset stuck capture
    DebugLog            = false -- set true to print upload errors
}

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 2. AUTO-FEEDBACK CONFIG
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local BNT_AUTO_FEEDBACK_CONFIG = {
    ChatId       = CONFIG.FeedbackChatId,
    WorkerUrl    = CONFIG.WorkerUrl,
    Title        = CONFIG.FeedbackTitle,
    Owner        = CONFIG.Owner,
    Community    = CONFIG.Community,
    CustomFooter = CONFIG.FeedbackFooter,
    BuildCaption = function(meta)
        local timeStr = os.date("%I:%M %p")
        local dateStr = os.date("%d/%m/%Y")
        local title   = CONFIG.FeedbackTitle or "Victory"
        local kills   = tostring(meta and meta.kills or 0) .. " Kills (Winner)"
        local rankStr = tostring(meta and meta.rank or "Ace")

        local lines = {
            string.format("<b>%s</b>", title), "",
            string.format("<blockquote>💀 <b>Kills  :</b> %s", kills),
            string.format("🧭 <b>Rank   :</b> %s", rankStr),
            string.format("⌛ <b>Time   :</b> %s | %s</blockquote>", timeStr, dateStr)
        }
        local footer = CONFIG.FeedbackFooter
        if footer and type(footer) == "table" and #footer > 0 then
            table.insert(lines, "")
            for _, fLine in ipairs(footer) do
                if fLine and fLine ~= "" then table.insert(lines, tostring(fLine)) end
            end
        end
        return table.concat(lines, "\n")
    end
}

_G._AF_CFG = BNT_AUTO_FEEDBACK_CONFIG
_G.BNT_AUTO_FEEDBACK_CONFIG = BNT_AUTO_FEEDBACK_CONFIG

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 3. STATE + TIMER MANAGER
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local _LOCAL_MATCH_KILLS = 0
local _GK_MatchFinishedTriggered = false
local _GK_LastVictoryTime = 0
local _GK_CaptureInProgress = false
local _GK_CaptureStartTime = nil
local _GK_PendingTimers = {}
local _GK_MetadataCache = nil

-- Central timer helper: self-removes on fire, tracks for cleanup
local function GK_AddTimer(delay, fn)
    local ticker = package.loaded["common.time_ticker"]
        or (pcall(require, "common.time_ticker") and require("common.time_ticker"))
    if not ticker or not ticker.AddTimerOnce then
        _pcall(fn)
        return
    end
    local wrapped
    wrapped = function()
        for i = #_GK_PendingTimers, 1, -1 do
            if _GK_PendingTimers[i] == wrapped then
                table.remove(_GK_PendingTimers, i)
                break
            end
        end
        _pcall(fn)
    end
    local tid = ticker.AddTimerOnce(delay, wrapped)
    -- Track regardless of tid success (safe for cleanup)
    _GK_PendingTimers[#_GK_PendingTimers + 1] = wrapped
    if not tid and CONFIG.DebugLog then
        print("[Auto-Feedback] AddTimerOnce returned nil")
    end
end

local function GK_ClearPendingTimers()
    local ticker = package.loaded["common.time_ticker"]
    if ticker and ticker.RemoveTimer then
        for _, ref in ipairs(_GK_PendingTimers) do
            _pcall(function() ticker.RemoveTimer(ref) end)
        end
    end
    _GK_PendingTimers = {}
end
_G._GK_ClearPendingTimers = GK_ClearPendingTimers

local function GK_ResetLocalKills()
    _LOCAL_MATCH_KILLS = 0
    _GK_MatchFinishedTriggered = false
    _G._GK_LastVictoryTime = 0
    GK_ClearPendingTimers()
    _GK_CaptureInProgress = false
    _GK_CaptureStartTime = nil
    _GK_MetadataCache = nil
end
_G._GK_ResetFeedbackState = GK_ResetLocalKills

_pcall(function()
    local EventSystem = EventSystem or (pcall(require, "common.event_system") and require("common.event_system"))
    if not EventSystem or not EventSystem.registEvent then return end
    pcall(require, "client.slua.config.event.event_define")
    pcall(require, "GameLua.Mod.BaseMod.GamePlay.Config.EventDefine")
    if EVENTTYPE_STATE and EVENTID_ON_MODE_POST_SWITCH_START then
        EventSystem:registEvent(EVENTTYPE_STATE, EVENTID_ON_MODE_POST_SWITCH_START, function()
            GK_ResetLocalKills()
        end)
    end
end)

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 4. RANK RESOLUTION
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local GK_TIER_NAME_MAP = {
    [101]="Bronze V",[102]="Bronze IV",[103]="Bronze III",[104]="Bronze II",[105]="Bronze I",
    [201]="Silver V",[202]="Silver IV",[203]="Silver III",[204]="Silver II",[205]="Silver I",
    [301]="Gold V",[302]="Gold IV",[303]="Gold III",[304]="Gold II",[305]="Gold I",
    [401]="Platinum V",[402]="Platinum IV",[403]="Platinum III",[404]="Platinum II",[405]="Platinum I",
    [501]="Diamond V",[502]="Diamond IV",[503]="Diamond III",[504]="Diamond II",[505]="Diamond I",
    [601]="Crown V",[602]="Crown IV",[603]="Crown III",[604]="Crown II",[605]="Crown I",
    [701]="Ace",[715]="Ace Master",[720]="Ace Dominator",[801]="Conqueror"
}
local GK_INTEGRAL_TYPE_MAP = {
    [1]="Bronze",[2]="Silver",[3]="Gold",[4]="Platinum",[5]="Diamond",
    [6]="Crown",[7]="Ace",[8]="Ace Master",[9]="Ace Dominator",[10]="Conqueror"
}

local function GK_ResolveRankName(segVal)
    if not segVal then return nil end
    if type(segVal) == "string" and not tonumber(segVal) and #segVal >= 3 then return segVal end
    local segNum = tonumber(segVal)
    if not segNum or segNum <= 0 or segNum >= 1000 then return nil end

    local okFunc, rankCfg = _pcall(function()
        local fu = FuncUtil or (package.loaded["common.func_util"] or (pcall(require, "common.func_util") and require("common.func_util")))
        if fu and fu.GetRankTableData then
            local sId = (DataMgr and DataMgr.season_id)
                or (_G.BP_STRUCT_BattleResultData and _G.BP_STRUCT_BattleResultData.SeasonNumber) or 0
            return fu.GetRankTableData(segNum, sId)
        end
    end)
    if okFunc and rankCfg and type(rankCfg) == "table" then
        local function _DecodeStr(v)
            if not v then return nil end
            if type(v) == "string" and #v > 0 and not tonumber(v) then return v end
            local num = tonumber(v)
            if num then
                local loc = nil
                _pcall(function()
                    local lu = LocUtil or (package.loaded["common.loc_util"] or (pcall(require, "common.loc_util") and require("common.loc_util")))
                    if lu and lu.GetLocalizeResStr then loc = lu.GetLocalizeResStr(num) end
                end)
                if loc and type(loc) == "string" and #loc > 0 then return loc end
            end
            if type(v) == "string" and #v > 0 then return v end
            return nil
        end
        local resName = _DecodeStr(rankCfg.Name) or _DecodeStr(rankCfg.IntegralTypeName)
        if resName and #resName > 0 then return resName end
        local itype = tonumber(rankCfg.IntegralTypeNew)
        if itype and GK_INTEGRAL_TYPE_MAP[itype] then return GK_INTEGRAL_TYPE_MAP[itype] end
    end

    if GK_TIER_NAME_MAP[segNum] then return GK_TIER_NAME_MAP[segNum] end

    if segNum >= 800 then return "Conqueror"
    elseif segNum >= 720 then return "Ace Dominator"
    elseif segNum >= 715 then return "Ace Master"
    elseif segNum >= 700 then return "Ace"
    elseif segNum >= 600 then return "Crown"
    elseif segNum >= 500 then return "Diamond"
    elseif segNum >= 400 then return "Platinum"
    elseif segNum >= 300 then return "Gold"
    elseif segNum >= 200 then return "Silver"
    elseif segNum >= 100 then return "Bronze"
    elseif segNum >= 1 and segNum <= 10 then return GK_INTEGRAL_TYPE_MAP[segNum] end
    return nil
end

local function GK_ResolveRankFromRating(ratingPoint)
    local rp = tonumber(ratingPoint)
    if not rp or rp <= 0 then return nil end
    if rp >= 5200 then return "Ace Dominator"
    elseif rp >= 4700 then return "Ace Master"
    elseif rp >= 4200 then return "Ace"
    elseif rp >= 3700 then return "Crown"
    elseif rp >= 3200 then return "Diamond"
    elseif rp >= 2700 then return "Platinum"
    elseif rp >= 2200 then return "Gold"
    elseif rp >= 1700 then return "Silver"
    else return "Bronze" end
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 5. PLAYER METADATA (deferred, cached)
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local function GK_GetPlayerMetadata(isVictory)
    local meta = { name="Player", uid="Unknown", kills=0, rank="Ace", isChicken=isVictory or false }

    _pcall(function()
        local GameplayData = nil
        _pcall(function() GameplayData = require("GameLua.GameCore.Data.GameplayData") end)
        local UIUtil = nil
        _pcall(function() UIUtil = require("client.common.ui_util") end)

        local PC = (GameplayData and GameplayData.GetPlayerController and GameplayData.GetPlayerController())
                or (UIUtil and UIUtil.GetPlayerController and UIUtil.GetPlayerController())
        local PS = (GameplayData and GameplayData.GetPlayerState and GameplayData.GetPlayerState())
                or (PC and PC.PlayerState)
                or (Client and Client.GetMyPlayerState and Client.GetMyPlayerState())
        local Char = (GameplayData and GameplayData.GetLocalCharacter and GameplayData.GetLocalCharacter())
                  or (PC and PC.GetPlayerCharacterSafety and PC:GetPlayerCharacterSafety())
                  or (PC and PC.Character)
                  or (Client and Client.GetLocalPlayerPawn and Client.GetLocalPlayerPawn())

        if not PS and Char and Char.GetPlayerStateSafety then
            local cps = Char:GetPlayerStateSafety()
            if cps and slua.isValid(cps) then PS = cps end
        end
        if not PS and PC and PC.GetPlayerCharacterSafety then
            local pcChar = PC:GetPlayerCharacterSafety()
            if pcChar and pcChar.GetPlayerStateSafety then
                local pcps = pcChar:GetPlayerStateSafety()
                if pcps and slua.isValid(pcps) then PS = pcps end
            end
        end

        if DataMgr and DataMgr.roleData and DataMgr.roleData.nickName and DataMgr.roleData.nickName ~= "" then
            meta.name = tostring(DataMgr.roleData.nickName)
        elseif PS and PS.PlayerName and PS.PlayerName ~= "" then
            meta.name = tostring(PS.PlayerName)
        elseif DataPool and DataPool.Get and DataPool:Get("RoleName") then
            meta.name = tostring(DataPool:Get("RoleName"))
        elseif DataPool and DataPool.Get and DataPool:Get("PlayerName") then
            meta.name = tostring(DataPool:Get("PlayerName"))
        end

        if DataMgr and DataMgr.roleData and DataMgr.roleData.uid and DataMgr.roleData.uid ~= 0 and DataMgr.roleData.uid ~= "" then
            meta.uid = tostring(DataMgr.roleData.uid)
        elseif PS and PS.PlayerUID and PS.PlayerUID ~= "" and PS.PlayerUID ~= "0" then
            meta.uid = tostring(PS.PlayerUID)
        elseif PS and PS.PlayerKey and PS.PlayerKey ~= 0 then
            meta.uid = tostring(PS.PlayerKey)
        elseif DataPool and DataPool.Get and DataPool:Get("UID") then
            meta.uid = tostring(DataPool:Get("UID"))
        end

        local resolvedKills = nil
        local myUidNum = tonumber(meta.uid)
        local myNameStr = meta.name

        if PS and slua.isValid(PS) and PS.Kills ~= nil then
            local k = tonumber(PS.Kills)
            if k and k >= 0 then resolvedKills = k end
        end
        _pcall(function()
            local btr = _G.BP_STRUCT_BattleResultData
            local teamList = (btr and btr.BP_ARRAY_TeammateList) or (btr and btr.TeammateList)
            if teamList and type(teamList) == "table" then
                for _, member in pairs(teamList) do
                    if member and member.Kill ~= nil then
                        local mUid = tonumber(member.UID or member.uid)
                        local mName = member.Name or member.name
                        local isSelf = (myUidNum and mUid and myUidNum == mUid)
                                    or (myNameStr and mName and myNameStr == mName)
                                    or (_G.BP_myname and mName and _G.BP_myname == mName)
                        if isSelf then
                            local tk = tonumber(member.Kill)
                            if tk and tk >= 0 and (not resolvedKills or tk > resolvedKills) then
                                resolvedKills = tk
                            end
                            break
                        end
                    end
                end
            end
        end)
        _pcall(function()
            local mvp = _G.BP_STRUCT_MVP_SpawnPlayerRoleInfo
            if mvp and mvp.Kill ~= nil then
                local mvpUid = tonumber(mvp.uid or mvp.UID)
                local mvpName = mvp.name or mvp.Name
                local isSelfMvp = (myUidNum and mvpUid and myUidNum == mvpUid)
                                or (myNameStr and mvpName and myNameStr == mvpName)
                if isSelfMvp then
                    local mk = tonumber(mvp.Kill)
                    if mk and mk >= 0 and (not resolvedKills or mk > resolvedKills) then
                        resolvedKills = mk
                    end
                end
            end
        end)
        if _LOCAL_MATCH_KILLS and _LOCAL_MATCH_KILLS > 0 then
            if not resolvedKills or _LOCAL_MATCH_KILLS > resolvedKills then
                resolvedKills = _LOCAL_MATCH_KILLS
            end
        end
        meta.kills = resolvedKills or 0

        local rawSeg    = nil
        local rawRating = nil

        _pcall(function()
            local btr = _G.BP_STRUCT_BattleResultData
            local rating = (btr and btr.BP_STRUCT_BTRating) or _G.BP_STRUCT_BTRating
            if rating then
                local nseg = tonumber(rating.new_segment)
                local oseg = tonumber(rating.old_segment)
                if nseg and nseg > 0 and nseg < 1000 then rawSeg = nseg
                elseif oseg and oseg > 0 and oseg < 1000 then rawSeg = oseg end
                local rp = tonumber(rating.rank_rating)
                if rp and rp > 0 then rawRating = rp end
            end
        end)

        if not rawSeg then
            _pcall(function()
                local btr = _G.BP_STRUCT_BattleResultData
                if btr then
                    local sbr = tonumber(btr.SeasonBestRank)
                    if sbr and sbr > 0 and sbr < 1000 then rawSeg = sbr end
                end
            end)
        end

        if not rawSeg then
            _pcall(function()
                if DataMgr and DataMgr.roleData and DataMgr.roleData.allzoneSegment then
                    local fu = FuncUtil or (package.loaded["common.func_util"] or (pcall(require, "common.func_util") and require("common.func_util")))
                    if fu and fu.GetCurMaxSegementLevel then
                        local lvl = fu.GetCurMaxSegementLevel(DataMgr.roleData.allzoneSegment)
                        local lvlNum = tonumber(lvl)
                        if lvlNum and lvlNum > 0 and lvlNum < 1000 then rawSeg = lvlNum end
                    end
                end
            end)
        end

        if not rawSeg then
            local rankCandidates = {
                PS and (PS.SegmentLevel or PS.segment_level),
                DataPool and DataPool.Get and DataPool:Get("SegmentLevel"),
                DataPool and DataPool.Get and DataPool:Get("CurMaxSegmentLevel")
            }
            for _, rc in ipairs(rankCandidates) do
                local rcn = tonumber(rc)
                if rcn and rcn > 0 and rcn < 1000 then rawSeg = rcn; break end
            end
        end

        local resolvedRank = nil
        if rawSeg then resolvedRank = GK_ResolveRankName(rawSeg) end
        if (not resolvedRank or #resolvedRank == 0) and rawRating then
            resolvedRank = GK_ResolveRankFromRating(rawRating)
        end
        if resolvedRank and #resolvedRank > 0 then meta.rank = resolvedRank end
    end)

    return meta
end

-- Cached wrapper: metadata called only once per match
local function GK_GetPlayerMetadataCached(isVictory)
    if _GK_MetadataCache then return _GK_MetadataCache end
    _GK_MetadataCache = GK_GetPlayerMetadata(isVictory)
    return _GK_MetadataCache
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 6. BASE64 ENCODER
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local function VIP_FastBase64Encode(data)
    if not data or #data == 0 then return "" end
    local b64str = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local b64 = {}
    for i = 0, 63 do b64[i] = string.byte(b64str, i + 1) end
    local eq = string.byte("=")
    local parts, n_parts = {}, 0
    local len, i = #data, 1
    while i <= len - 2 do
        local b1, b2, b3 = string.byte(data, i, i + 2)
        local n = b1 * 65536 + b2 * 256 + b3
        n_parts = n_parts + 1
        parts[n_parts] = string.char(b64[math.floor(n/262144)], b64[math.floor(n/4096)%64], b64[math.floor(n/64)%64], b64[n%64])
        i = i + 3
    end
    local remaining = len - i + 1
    if remaining == 2 then
        local b1, b2 = string.byte(data, i, i + 1)
        local n = b1 * 65536 + b2 * 256
        n_parts = n_parts + 1
        parts[n_parts] = string.char(b64[math.floor(n/262144)], b64[math.floor(n/4096)%64], b64[math.floor(n/64)%64], eq)
    elseif remaining == 1 then
        local b1 = string.byte(data, i)
        local n = b1 * 65536
        n_parts = n_parts + 1
        parts[n_parts] = string.char(b64[math.floor(n/262144)], b64[math.floor(n/4096)%64], eq, eq)
    end
    return table.concat(parts)
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 7. HTTP POST TO WORKER
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local function VIP_PostToWorker(endpoint, bodyData, customHeaders, cb)
    _pcall(function()
        local workerUrl = CONFIG.WorkerUrl
        if not workerUrl or workerUrl == "" then return end
        local ModMgr = _G.ModuleManager or package.loaded["GameLua.GameCore.Framework.ModuleManager"]
        if not ModMgr then _pcall(function() ModMgr = require("GameLua.GameCore.Framework.ModuleManager") end) end
        local http = ModMgr and ModMgr.GetModule and ModMgr.GetModule(ModMgr.CommonModuleConfig.http_manager)
        local targetUrl = workerUrl .. endpoint
        local headers = {
            ["Content-Type"]    = "text/plain",
            ["User-Agent"]      = CONFIG.UserAgent,
            [CONFIG.SessionTokenHeader] = tostring(_G._SESSION_TOKEN or "")
        }
        if customHeaders and type(customHeaders) == "table" then
            for k, v in pairs(customHeaders) do headers[k] = tostring(v) end
        end
        if http and http.Post then
            http:Post(targetUrl, headers, bodyData, nil, function(success, data, content, result)
                if CONFIG.DebugLog and not success then
                    print("[Auto-Feedback] Upload failed:", tostring(data))
                end
                if cb then _pcall(cb, success, data, content, result) end
            end, 30)
        end
    end)
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 8. SCREENSHOT HELPERS (fast-path first)
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local function GK_BufferToString(buf)
    if not buf then return nil end
    if type(buf) == "string" and #buf > 50 then return buf end
    if type(buf) == "table" and #buf > 50 then
        local t = {}
        for i = 1, #buf do t[i] = string.char(buf[i]) end
        return table.concat(t)
    end
    local ok, s = _pcall(function() return tostring(buf) end)
    if ok and s and #s > 50 then return s end
    return nil
end

local function GK_ReadScreenshotBytes(ShotPath)
    if not ShotPath or ShotPath == "" then return nil end

    -- FAST PATH: direct read first
    local fileData = nil
    _pcall(function()
        local f = io.open(ShotPath, "rb")
        if f then fileData = f:read("*a"); f:close() end
    end)
    if fileData and #fileData > 200 then return fileData, ShotPath end

    -- SLOW PATH: fallback
    local candidates = {}
    _pcall(function()
        local bOk, BusinessHelper = _pcall(import, "BusinessHelper")
        if bOk and BusinessHelper and BusinessHelper.GetMobileBasePath then
            local abs = BusinessHelper.GetMobileBasePath(ShotPath)
            if abs and abs ~= "" then table.insert(candidates, abs) end
        end
    end)
    local savedDir = Client and Client.ProjectSavedDir and Client.ProjectSavedDir() or ""
    if savedDir ~= "" then
        table.insert(candidates, savedDir .. ShotPath)
        table.insert(candidates, savedDir .. "Screenshots/" .. ShotPath)
    end

    local sh = import("ScriptHelperClient") or ScriptHelperClient
    for _, path in ipairs(candidates) do
        if path and path ~= "" then
            local fd = nil
            _pcall(function()
                local f = io.open(path, "rb")
                if f then fd = f:read("*a"); f:close() end
            end)
            if fd and #fd > 200 then return fd, path end
            _pcall(function()
                if sh and sh.LoadFileToArrayByFullPath then
                    fd = GK_BufferToString(sh.LoadFileToArrayByFullPath(path))
                end
                if (not fd or #fd == 0) and Client and Client.LoadFileToArrayByFullPath then
                    fd = GK_BufferToString(Client.LoadFileToArrayByFullPath(path))
                end
            end)
            if fd and #fd > 200 then return fd, path end
        end
    end
    return nil, ShotPath
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 9. SEND SCREENSHOT (deferred encode + metadata, cached)
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local function GK_SendRawBytesToWorker(fileBytes, isVictory)
    _pcall(function()
        if not fileBytes or #fileBytes < 100 then return end

        GK_AddTimer(CONFIG.MetadataDelay, function()
            local b64Payload = VIP_FastBase64Encode(fileBytes)
            if not b64Payload or #b64Payload < 100 then return end

            local meta = GK_GetPlayerMetadataCached(isVictory)
            local customCaption = nil
            local cfg = _G._AF_CFG or BNT_AUTO_FEEDBACK_CONFIG or {}
            if cfg.BuildCaption and type(cfg.BuildCaption) == "function" then
                local okCap, capRes = _pcall(cfg.BuildCaption, meta)
                if okCap and capRes and type(capRes) == "string" and #capRes > 0 then
                    customCaption = capRes
                end
            end

            local metaHeaders = {
                ["X-Meta-Chat-Id"]   = tostring(cfg.ChatId or CONFIG.FeedbackChatId or ""),
                ["X-Meta-Brand"]     = tostring(CONFIG.BrandName or "VIP"),
                ["X-Meta-Owner"]     = tostring(CONFIG.Owner or ""),
                ["X-Meta-Developer"] = tostring(CONFIG.Owner or ""),
                ["X-Meta-Community"] = tostring(CONFIG.Community or ""),
                ["X-Meta-Title"]     = tostring(CONFIG.FeedbackTitle or "Victory"),
                ["X-Meta-Name-B64"]  = VIP_FastBase64Encode(meta.name or "Player"),
                ["X-Meta-Uid"]       = tostring(meta.uid or "Unknown"),
                ["X-Meta-Kills"]     = tostring(meta.kills or 0),
                ["X-Meta-Rank"]      = tostring(meta.rank or "Ace"),
                ["X-Meta-Chicken"]   = tostring(meta.isChicken == true),
                [CONFIG.SessionTokenHeader] = tostring(_G._SESSION_TOKEN or "")
            }
            if customCaption then
                metaHeaders["X-Meta-Caption-B64"] = VIP_FastBase64Encode(customCaption)
            end
            VIP_PostToWorker(CONFIG.ScreenshotPath, b64Payload, metaHeaders, function() end)
        end)
    end)
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 10. CAPTURE + RESIZE + SEND
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local function GK_TakeAndSendScreenshot(isVictory)
    -- Safety: force-reset if stuck > CaptureTimeoutSec
    if _GK_CaptureInProgress then
        local now = os.time()
        if _GK_CaptureStartTime and (now - _GK_CaptureStartTime > CONFIG.CaptureTimeoutSec) then
            _GK_CaptureInProgress = false
            _GK_CaptureStartTime = nil
        else
            return
        end
    end
    _GK_CaptureInProgress = true
    _GK_CaptureStartTime = os.time()

    _pcall(function()
        local ScreenshotMaker = import("ScreenshotMaker")
        if not ScreenshotMaker then
            _GK_CaptureInProgress = false
            _GK_CaptureStartTime = nil
            return
        end

        local savedDir = Client and Client.ProjectSavedDir and Client.ProjectSavedDir() or ""
        local rawPath    = savedDir .. "Screenshots/raw_autofb.jpg"
        local scaledPath = savedDir .. "Screenshots/sec_fb_autofb.jpg"

        local UIUtil = nil
        _pcall(function() UIUtil = require("client.common.ui_util") end)
        local GameInstance = UIUtil and UIUtil.GetGameInstance and UIUtil.GetGameInstance()

        local function ProcessCapture(capturePath)
            GK_AddTimer(0.8, function()
                local bResized = false
                _pcall(function()
                    if ScreenshotMaker.ResizePicture then
                        ScreenshotMaker.ResizePicture(capturePath, CONFIG.ResizeScale, scaledPath)
                        bResized = true
                    end
                end)
                if bResized then
                    GK_AddTimer(0.3, function()
                        local fileData = GK_ReadScreenshotBytes(scaledPath)
                        if not fileData or #fileData < 5000 then
                            fileData = GK_ReadScreenshotBytes(capturePath)
                        end
                        if fileData then GK_SendRawBytesToWorker(fileData, isVictory) end
                        _GK_CaptureInProgress = false
                        _GK_CaptureStartTime = nil
                    end)
                else
                    local fileData = GK_ReadScreenshotBytes(capturePath)
                    if fileData then GK_SendRawBytesToWorker(fileData, isVictory) end
                    _GK_CaptureInProgress = false
                    _GK_CaptureStartTime = nil
                end
            end)
        end

        if GameInstance and GameInstance.EnginePreTick then
            local _fired = false
            local _callback
            _callback = function()
                if _fired then return end
                _fired = true
                -- Try all known removal method names
                _pcall(function()
                    local preTick = GameInstance.EnginePreTick
                    if preTick.Remove then preTick:Remove(_callback)
                    elseif preTick.UnBind then preTick:UnBind(_callback)
                    elseif preTick.RemoveListener then preTick:RemoveListener(_callback)
                    end
                end)
                local ShotPath = ScreenshotMaker.MakePictureByName(rawPath, true)
                ProcessCapture(ShotPath or rawPath)
            end
            GameInstance.EnginePreTick:Add(_callback)
        else
            local ShotPath = ScreenshotMaker.MakePictureByName(rawPath, true)
            ProcessCapture(ShotPath or rawPath)
        end
    end)
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 11. TRIGGER MATCH END
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local function GK_TriggerMatchEndFeedback(sourceReason)
    _pcall(function()
        if _GK_MatchFinishedTriggered then return end
        local now = os.time()
        if _G._GK_LastVictoryTime and (now - _G._GK_LastVictoryTime < 30) then return end

        local GameStatus = package.loaded["client.slua.config.GameStatus"] or (pcall(require, "client.slua.config.GameStatus") and require("client.slua.config.GameStatus"))
        if GameStatus and GameStatus.IsInLobbyOrMainCity and GameStatus.IsInLobbyOrMainCity() then return end
        if Client and Client.IsInLobby and Client.IsInLobby() then return end

        local gp = require("GameLua.GameCore.Data.GameplayData")
        local uGameState = gp and gp.GetGameState and gp.GetGameState()
        if not uGameState or not slua.isValid(uGameState) then return end
        if uGameState.GetGameModeState and uGameState:GetGameModeState() == "ReadyState" then return end

        local EGameModeType = import("EGameModeType")
        local gm = uGameState.GameModeType
        if gm and (gm == EGameModeType.EDeathMatchGameMode
                or gm == EGameModeType.EVehicleWar_CAMP
                or gm == EGameModeType.EXAndT
                or gm == EGameModeType.ECreativeModeGameMode) then return end

        local btr = _G.BP_STRUCT_BattleResultData
        if btr then
            local r = btr.team_rank or btr.person_rank
            if r and tonumber(r) and tonumber(r) > 1 then return end
        end

        _G._GK_LastVictoryTime = now
        _GK_MatchFinishedTriggered = true

        GK_ClearPendingTimers()
        _GK_MetadataCache = nil  -- new match = fresh metadata

        GK_AddTimer(1.8, function() GK_TakeAndSendScreenshot(true) end)
    end)
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 12. UI / EVENT HOOKS
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local function GK_InstallVictoryHooks()
    _pcall(function()
        local okUI, UIManager = pcall(require, "client.slua_ui_framework.manager")
        if okUI and UIManager and UIManager.ShowUI and not UIManager._gk_vic_hooked then
            local origShowUI = UIManager.ShowUI
            UIManager.ShowUI = function(config, ...)
                _pcall(function()
                    if not config then return end
                    local mName = tostring(config.moduleName or "")
                    local pName = tostring(config.path or "")
                    local kName = tostring(config.keyName or "")
                    if string.find(mName, "BattleResultCountDown_UICtrl")
                       or string.find(pName, "GameOverCountDown_UIBP")
                       or kName == "GameOverCountDown_UIBP" then
                        GK_TriggerMatchEndFeedback("GameOverCountDown")
                    end
                    if string.find(mName, "BattleResultChickenUI")
                       or string.find(pName, "Medal_ChickenDinner_UIBP")
                       or kName == "BattleResultChickenUI" then
                        GK_TriggerMatchEndFeedback("ChickenDinnerMedal")
                    end
                end)
                return origShowUI(config, ...)
            end
            UIManager._gk_vic_hooked = true
        end

        pcall(require, "client.slua.config.event.event_define")
        pcall(require, "GameLua.Mod.BaseMod.GamePlay.Config.EventDefine")
        local EventSystem = EventSystem or (pcall(require, "common.event_system") and require("common.event_system"))
        if EventSystem and EventSystem.registEvent then
            if EVENTTYPE_ACCOUNT and EVENTID_BATTLE_RESULT_ENTER_PROTECT then
                EventSystem:registEvent(EVENTTYPE_ACCOUNT, EVENTID_BATTLE_RESULT_ENTER_PROTECT, function()
                    GK_TriggerMatchEndFeedback("EnterProtect")
                end)
            end
            if EVENTTYPE_ACCOUNT and EVENTID_BATTLE_RESULT_BEGIN_PERFORMANCE then
                EventSystem:registEvent(EVENTTYPE_ACCOUNT, EVENTID_BATTLE_RESULT_BEGIN_PERFORMANCE, function()
                    GK_TriggerMatchEndFeedback("BeginPerformance")
                end)
            end
        end
    end)
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 13. AUTO-START
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
local function GK_StartAutoFeedbackEngine()
    GK_InstallVictoryHooks()
end

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 14. GLOBAL EXPORTS
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
_G._GK_ResetFeedbackState         = GK_ResetLocalKills
_G._GK_ScreenshotLoop             = function() end
_G._GK_TriggerMatchEndFeedback    = GK_TriggerMatchEndFeedback
_G._AF_SHOT                       = GK_TakeAndSendScreenshot
_G._GK_TakeAndSendScreenshot      = GK_TakeAndSendScreenshot
_G._AF_STARTED                    = true
_G._GK_FeedbackStarted            = true
_G.GK_StartAutoFeedbackEngine     = GK_StartAutoFeedbackEngine
_G._GK_ResetLocalKills            = GK_ResetLocalKills
_G._GK_ClearPendingTimers         = GK_ClearPendingTimers
_G._GK_AddTimer                   = GK_AddTimer

-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
-- 15. AUTO-START ON LOAD
-- ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
pcall(function()
    if GK_StartAutoFeedbackEngine then pcall(GK_StartAutoFeedbackEngine) end
end)

print("[Auto-Feedback] Engine loaded (Super Smooth v5 - final). Ready for Victory screenshots.")
-- ============================================================
-- LUCKY EGG ESP SYSTEM
-- ============================================================
_G.RealNow = _G.RealNow or function() return os.clock() end
_G.LastScanLuckyEggTime = _G.LastScanLuckyEggTime or 0
_G.CachedLuckyEggs = _G.CachedLuckyEggs or {}
_G.LuckyEggESP_MaxLabels = _G.LuckyEggESP_MaxLabels or 40

local C_EGG = { R = 255, G = 165, B = 0, A = 255 }
local LuckyEggDatabase = {
    [2230001] = { name = "Lv. 1 Lucky Egg", color = C_EGG },
    [2230002] = { name = "Lv. 2 Lucky Egg", color = C_EGG },
    [2230003] = { name = "Lv. 3 Lucky Egg", color = C_EGG },
    [2230004] = { name = "Lv. 4 Lucky Egg", color = C_EGG },
}

local function isPickedUp(item)
    if not item or not slua.isValid(item) then return true end
    if item.bHidden then return true end
    local picked = false
    pcall(function()
        if item.bPickedUp == true then picked = true end
        if item.bIsPickedUp == true then picked = true end
        if item.PickUpState ~= nil and item.PickUpState ~= 0 then picked = true end
        if item.IsPendingKill and item:IsPendingKill() then picked = true end
        if item.Owner and slua.isValid(item.Owner) then picked = true end
    end)
    return picked
end

_G.RunLuckyEggESP = function(pc)
    if not _G.BNTMODConfig.EspLuckyEgg then
        _G.CachedLuckyEggs = {}
        return
    end
    local curTime = _G.RealNow()
    if curTime - (_G.LastScanLuckyEggTime or 0) < 0.3 then return end
    _G.LastScanLuckyEggTime = curTime

    local GameplayData = package.loaded["GameLua.GameCore.Data.GameplayData"]
        or require("GameLua.GameCore.Data.GameplayData")
    local player = GameplayData and GameplayData.GetPlayerCharacter
        and GameplayData.GetPlayerCharacter()
    if not player or not slua.isValid(player) then return end

    local APickUp = import("PickUpWrapperActor") or import("STPickupWrapperActor")
    if not APickUp then return end
    local Actors = Game and Game.GetActorsByClass and Game:GetActorsByClass(APickUp)
    if not Actors then return end

    local candidates = {}
    local count = (Actors.Num and Actors:Num()) or 0
    for i = 0, count - 1 do
        local item = Actors:Get(i)
        if slua.isValid(item) and not item.bHidden then
            local itemId = nil
            if item.DefineID and item.DefineID.TypeSpecificID then
                itemId = item.DefineID.TypeSpecificID
            elseif item.DefineId then
                itemId = item.DefineId
            end
            local data = itemId and LuckyEggDatabase[itemId]
            if data and not isPickedUp(item) then
                local dist = 0
                pcall(function() dist = player:GetDistanceTo(item) end)
                candidates[#candidates + 1] = {
                    act = item,
                    name = data.name,
                    color = data.color,
                    d = dist or 0,
                    off = { X = 0, Y = 0, Z = 40 },
                }
            end
        end
    end
    table.sort(candidates, function(a, b) return (a.d or 0) < (b.d or 0) end)

    local newList = {}
    local maxN = _G.LuckyEggESP_MaxLabels or 40
    for i = 1, math.min(#candidates, maxN) do
        newList[i] = candidates[i]
    end
    _G.CachedLuckyEggs = newList
end

_G.DrawLuckyEggESP = function(pc)
    if not _G.BNTMODConfig.EspLuckyEgg then return end
    local list = _G.CachedLuckyEggs
    if not list or #list == 0 then return end

    local MyHUD = nil
    pcall(function()
        if pc and pc.MyHUD then MyHUD = pc.MyHUD end
        if not MyHUD and slua_GameFrontendHUD then
            local c = slua_GameFrontendHUD:GetPlayerController()
            if c and c.MyHUD then MyHUD = c.MyHUD end
        end
    end)
    if not MyHUD or not MyHUD.AddDebugText then return end

    for _, it in ipairs(list) do
        if not isPickedUp(it.act) then
            local distM = (it.d or 0) / 100
            local grouped = math.floor(distM / 10) * 10
            local scale = math.max(0.7, 1.2 - (grouped / 400))
            local text = string.format("%s [%dm]", it.name, math.floor(distM))
            local col = it.color or C_EGG
            pcall(function()
                MyHUD:AddDebugText(
                    text, it.act,
                    0.06,
                    it.off or { X = 0, Y = 0, Z = 40 },
                    it.off or { X = 0, Y = 0, Z = 40 },
                    col, true, false, true, nil, scale, true
                )
            end)
        end
    end
end

_G.StartLuckyEggESPLoop = function()
    if _G._LuckyEggESPLoopRunning then return end
    _G._LuckyEggESPLoopRunning = true
    local ok, ticker = pcall(require, "common.time_ticker")
    if not (ok and ticker and ticker.AddTimerLoop) then return end

    ticker.AddTimerLoop(0, function()
        pcall(function()
            local GD = package.loaded["GameLua.GameCore.Data.GameplayData"]
                or require("GameLua.GameCore.Data.GameplayData")
            local pc = GD and GD.GetPlayerController and GD.GetPlayerController()
            _G.RunLuckyEggESP(pc)
            _G.DrawLuckyEggESP(pc)
        end)
    end, -1, 0.01)
end

pcall(_G.StartLuckyEggESPLoop)
print("LUCKY EGG ESP LOADED")
    
    pcall(function()
        local weapon = nil
        pcall(function()
            local weaponManager = localPlayer.WeaponManagerComponent
            if Valid(weaponManager) and type(weaponManager.GetCurrentWeapon) == "function" then
                weapon = weaponManager:GetCurrentWeapon()
            end
        end)
        if not Valid(weapon) then
            if type(localPlayer.GetCurrentShootWeapon) == "function" then weapon = localPlayer:GetCurrentShootWeapon()
            elseif type(localPlayer.GetCurrentWeapon) == "function" then weapon = localPlayer:GetCurrentWeapon() end
        end
        if Valid(weapon) then
            local entities = {}
            if Valid(weapon.ShootWeaponEntity_GEN_VARIABLE) then table.insert(entities, weapon.ShootWeaponEntity_GEN_VARIABLE) end
            if Valid(weapon.ShootWeaponEntity) then table.insert(entities, weapon.ShootWeaponEntity) end
            if Valid(weapon.ShootWeaponComponent) and Valid(weapon.ShootWeaponComponent.ShootWeaponEntityComponent) then 
                table.insert(entities, weapon.ShootWeaponComponent.ShootWeaponEntityComponent) 
            end
            for _, entity in ipairs(entities) do
                local crosshairOn = _G.BNTMODConfig.Crosshair or _G.BNTMODConfig.Accuracy
                if crosshairOn then
                    if not entity.OriginalStatsCached then
                        entity.OriginalStatsCached = {
                            GameDeviationFactor = entity.GameDeviationFactor,
                            GameDeviationAccuracy = entity.GameDeviationAccuracy
                        }
                    end
                    if _G.BNTMODConfig.Crosshair then entity.GameDeviationFactor = 0.0 end
                    if _G.BNTMODConfig.Accuracy then entity.GameDeviationAccuracy = 0.0 end
                    entity.CrosshairModActive = true
                elseif entity.CrosshairModActive then
                    if entity.OriginalStatsCached then
                        local orig = entity.OriginalStatsCached
                        entity.GameDeviationFactor = orig.GameDeviationFactor
                        entity.GameDeviationAccuracy = orig.GameDeviationAccuracy
                    end
                    entity.CrosshairModActive = false
                end
            end
        end
    end)

local GameplayData, gameplayDataReady, lockedTarget, lastAimRotation, aimActive = nil, false, nil, nil, false

pcall(function()
	local ok, module = pcall(require, "GameLua.GameCore.Data.GameplayData")
	if ok and module then GameplayData = module; gameplayDataReady = true end
end)

local function valid(v)
	if v == nil then return false end
	local slua = rawget(_G, "slua")
	if slua and type(slua.isValid) == "function" then
		local ok, res = pcall(slua.isValid, v)
		return ok and res == true
	end
	return true
end

local NativeRotator = FRotator
local ImportedRotator
local function MakeNativeRotator(pitch, yaw, roll)
    if NativeRotator ~= nil then return NativeRotator(pitch, yaw, roll) end
    if ImportedRotator == nil then ImportedRotator = import("/Script/CoreUObject.Rotator") end
    local value = ImportedRotator()
    value.Pitch, value.Yaw, value.Roll = pitch, yaw, roll
    return value
end

local function normalize_angle(a)
	while a > 180.0 do a = a - 360.0 end
	while a < -180.0 do a = a + 360.0 end
	return a
end

local function atan2(y, x)
	if x > 0 then return math.atan(y / x)
	elseif x < 0 and y >= 0 then return math.atan(y / x) + math.pi
	elseif x < 0 and y < 0 then return math.atan(y / x) - math.pi
	elseif x == 0 and y > 0 then return math.pi / 2
	elseif x == 0 and y < 0 then return -math.pi / 2 end
	return 0
end

pcall(function()
	if not _G.BNTMODConfig.MortarAim then
		if aimActive then aimActive = false; lockedTarget = nil; lastAimRotation = nil end
		return
	end
	local uCon = slua_GameFrontendHUD and slua_GameFrontendHUD:GetPlayerController()
	if not valid(uCon) then return end
	local pawn = uCon:GetPlayerCharacterSafety()
	if not valid(pawn) then return end
	local camera = uCon.PlayerCameraManager
	if not valid(camera) then return end

	local camLoc, camRot = camera:GetCameraLocation(), camera:GetCameraRotation()
	if not camLoc or not camRot then return end

	local weapon = pawn.CurrentWeapon or (type(pawn.GetCurrentWeapon) == "function" and pawn:GetCurrentWeapon())
	local mortarState = 0
	pcall(function() mortarState = weapon and weapon.MortarState or 0 end)

	if not valid(weapon) or (mortarState ~= 2 and not string.find(string.lower(tostring(weapon)), "mortar", 1, true)) then
		if aimActive then aimActive = false; lockedTarget = nil; lastAimRotation = nil end
		return
	end
	if not aimActive then aimActive = true end

	local mortarCond = _G.BNTMODState.CustomTextData.MortarCond or 2
	local isFiring = false
	pcall(function() isFiring = weapon.bIsFiring or weapon.IsFiring or false end)
	if mortarCond == 1 and not isFiring then return end

	local maxDistMeters = _G.BNTMODState.CustomTextData.MortarDist or 600
	local fovVal = _G.BNTMODState.CustomTextData.MortarFOV or 40
	local speedVal = _G.BNTMODState.CustomTextData.MortarSpeed or 30

	if lockedTarget and lastAimRotation then
		local y_d = math.abs(normalize_angle(camRot.Yaw - lastAimRotation.Yaw))
		local p_d = math.abs(normalize_angle(camRot.Pitch - lastAimRotation.Pitch))
		if y_d > 3.5 or p_d > 3.5 then lockedTarget = nil; lastAimRotation = nil end
	end
	if lockedTarget then
		local pLoc, tLoc = pawn:K2_GetActorLocation(), lockedTarget:K2_GetActorLocation()
		if not pLoc or not tLoc or (lockedTarget.bDead == true) or (math.sqrt((tLoc.X - pLoc.X)^2 + (tLoc.Y - pLoc.Y)^2) / 100.0 > maxDistMeters) then
			lockedTarget = nil
		end
	end
	if not lockedTarget and GameplayData then
		local bestScore, bestTarget = fovVal, nil
		local function scan(list)
			if type(list) ~= "table" then return end
			for _, actor in pairs(list) do
				if valid(actor) and actor ~= pawn then
					local tLoc = actor:K2_GetActorLocation()
					if tLoc then
						local dx, dy = tLoc.X - camLoc.X, tLoc.Y - camLoc.Y
						local horiz = math.sqrt(dx * dx + dy * dy)
						if (horiz / 100.0) <= maxDistMeters then
							local yaw = atan2(dy, dx) * (180.0 / math.pi)
							local y_d = math.abs(normalize_angle(yaw - camRot.Yaw))
							if y_d <= fovVal then
								if y_d < bestScore then bestScore = y_d; bestTarget = actor end
							end
						end
					end
				end
			end
		end
		if type(GameplayData.GetAllPlayerCharacters) == "function" then scan(GameplayData.GetAllPlayerCharacters()) end
		lockedTarget = bestTarget
	end
	if lockedTarget then
		local pLoc, tLoc = pawn:K2_GetActorLocation(), lockedTarget:K2_GetActorLocation()
		if pLoc and tLoc then
			local dx, dy, dz = tLoc.X - pLoc.X, tLoc.Y - pLoc.Y, tLoc.Z - pLoc.Z
			local horiz = math.sqrt(dx * dx + dy * dy)
			local vel = 9070.0
			pcall(function() vel = tonumber(weapon:GetBulletFireSpeedFromEntity()) or 9070.0 end)
			local g = 980.0 * 2.8
			local v2, v4 = vel * vel, (vel * vel) * (vel * vel)
			local disc = v4 - (g * g * horiz * horiz) - (2.0 * g * dz * v2)
			local b_pitch = disc < 0 and 45.0 or math.min(88.0, math.max(45.0, math.atan((v2 + math.sqrt(disc)) / (g * horiz)) * (180.0 / math.pi)))
			local pitch = math.min(30.0, math.max(-60.0, (b_pitch - 45.0) * 2.093 - 60.0))
			local yaw = atan2(dy, dx) * (180.0 / math.pi)
			local targetRot = MakeNativeRotator(pitch, yaw, 0)
			local interpSpeed = math.max(1, speedVal) * 0.1
			local currentRot = camRot
			local finalPitch = currentRot.Pitch + (normalize_angle(targetRot.Pitch - currentRot.Pitch) * interpSpeed)
			local finalYaw = currentRot.Yaw + (normalize_angle(targetRot.Yaw - currentRot.Yaw) * interpSpeed)
			local rot = MakeNativeRotator(finalPitch, finalYaw, 0)
			pcall(function()
				camera.bLimitViewPitch, camera.bLimitViewYaw = false, false
				camera.ViewPitchMin, camera.ViewPitchMax = -89.9, 89.9
				if type(pawn.K2_SetActorRotation) == "function" then pawn:K2_SetActorRotation(MakeNativeRotator(0, finalYaw, 0), false) end
				pawn.BaseAimRotation, uCon.ControlRotation = rot, rot
			end)
			lastAimRotation = rot
		end
	end
end) 

if _G.BNTMODConfig and (_G.BNTMODConfig.EspRifleCategory or _G.BNTMODConfig.EspSniperCategory or _G.BNTMODConfig.EspSMGCategory or _G.BNTMODConfig.EspShotgunCategory or _G.BNTMODConfig.EspVehicleCategory) then
    pcall(function()
        local MyHUD = Cached_MyHUD
        if Valid(MyHUD) then
            if not _G.CachedGameplayStatics then _G.CachedGameplayStatics = import("GameplayStatics") end
            if not _G.CachedActorClass_ForWeapon then _G.CachedActorClass_ForWeapon = import("Actor") end 
            if not _G.CachedWeaponArray then _G.CachedWeaponArray = slua.Array(UEnums.EPropertyClass.Object, _G.CachedActorClass_ForWeapon) end
            if not _G.ActorWeaponCacheInit then
                _G.NonWeaponCache = setmetatable({}, { __mode = "k" })
                _G.ActorWeaponCacheInit = true
            end
            if not _G.ActorVehicleCacheInit then
                _G.NonVehicleCache = setmetatable({}, { __mode = "k" })
                _G.ActorVehicleCacheInit = true
            end
            local ui_util = require("client.common.ui_util")
            local gameInstance = ui_util and ui_util.GetGameInstance()
            if gameInstance and _G.CachedGameplayStatics then
                local curTime = os.clock()
                if not _G.LastWeaponScanTime or (curTime - _G.LastWeaponScanTime) > SCAN_INTERVAL then
                    _G.LastWeaponScanTime = curTime
                    local allActors = _G.CachedGameplayStatics.GetAllActorsOfClass(gameInstance, _G.CachedActorClass_ForWeapon, _G.CachedWeaponArray)
                    local weaponList = {}
                    local vehicleList = {}
                    if allActors then
                        for _, actor in pairs(allActors) do
                            if slua.isValid(actor) and not actor.bHidden and not actor.bTearOff then
                                if not _G.NonWeaponCache[actor] then
                                    local isMatchedWeapon = false
                                    local detectedWeaponName = "WEAPON"
                                    local nameLower = nil
                                    pcall(function() nameLower = string.lower(type(actor.GetName) == "function" and actor:GetName() or tostring(actor)) end)
                                    if nameLower then
                                        if string.find(nameLower, "m416") or string.find(nameLower, "rifle_m4") then isMatchedWeapon, detectedWeaponName = true, "M416"
                                        elseif string.find(nameLower, "akm") then isMatchedWeapon, detectedWeaponName = true, "AKM"
                                        elseif string.find(nameLower, "scar") then isMatchedWeapon, detectedWeaponName = true, "SCAR-L"
                                        elseif string.find(nameLower, "m16a4") then isMatchedWeapon, detectedWeaponName = true, "M16A4"
                                        elseif string.find(nameLower, "m762") then isMatchedWeapon, detectedWeaponName = true, "M762"
                                        elseif string.find(nameLower, "groza") then isMatchedWeapon, detectedWeaponName = true, "Groza"
                                        elseif string.find(nameLower, "aug") then isMatchedWeapon, detectedWeaponName = true, "AUG"
                                        elseif string.find(nameLower, "qbz") then isMatchedWeapon, detectedWeaponName = true, "QBZ"
                                        elseif string.find(nameLower, "g36c") then isMatchedWeapon, detectedWeaponName = true, "G36C"
                                        elseif string.find(nameLower, "famas") then isMatchedWeapon, detectedWeaponName = true, "FAMAS"
                                        elseif string.find(nameLower, "kar98k") then isMatchedWeapon, detectedWeaponName = true, "Kar98k"
                                        elseif string.find(nameLower, "m24") then isMatchedWeapon, detectedWeaponName = true, "M24"
                                        elseif string.find(nameLower, "awm") then isMatchedWeapon, detectedWeaponName = true, "AWM"
                                        elseif string.find(nameLower, "sks") then isMatchedWeapon, detectedWeaponName = true, "SKS"
                                        elseif string.find(nameLower, "slr") then isMatchedWeapon, detectedWeaponName = true, "SLR"
                                        elseif string.find(nameLower, "mini14") then isMatchedWeapon, detectedWeaponName = true, "Mini14"
                                        elseif string.find(nameLower, "mk14") then isMatchedWeapon, detectedWeaponName = true, "Mk14"
                                        elseif string.find(nameLower, "vss") then isMatchedWeapon, detectedWeaponName = true, "VSS"
                                        elseif string.find(nameLower, "qbu") then isMatchedWeapon, detectedWeaponName = true, "QBU"
                                        elseif string.find(nameLower, "mosin") then isMatchedWeapon, detectedWeaponName = true, "Mosin"
                                        elseif string.find(nameLower, "amr") or string.find(nameLower, "lynx") then isMatchedWeapon, detectedWeaponName = true, "AMR"
                                        elseif string.find(nameLower, "ump45") or string.find(nameLower, "ump9") then isMatchedWeapon, detectedWeaponName = true, "UMP45"
                                        elseif string.find(nameLower, "uzi") then isMatchedWeapon, detectedWeaponName = true, "UZI"
                                        elseif string.find(nameLower, "vector") then isMatchedWeapon, detectedWeaponName = true, "Vector"
                                        elseif string.find(nameLower, "thompson") or string.find(nameLower, "tommy") then isMatchedWeapon, detectedWeaponName = true, "Tommy"
                                        elseif string.find(nameLower, "bizon") then isMatchedWeapon, detectedWeaponName = true, "Bizon"
                                        elseif string.find(nameLower, "mp5k") then isMatchedWeapon, detectedWeaponName = true, "MP5K"
                                        elseif string.find(nameLower, "p90") then isMatchedWeapon, detectedWeaponName = true, "P90"
                                        elseif string.find(nameLower, "m249") then isMatchedWeapon, detectedWeaponName = true, "M249"
                                        elseif string.find(nameLower, "dp28") then isMatchedWeapon, detectedWeaponName = true, "DP-28"
                                        elseif string.find(nameLower, "mg3") then isMatchedWeapon, detectedWeaponName = true, "MG3"
                                        elseif string.find(nameLower, "s686") then isMatchedWeapon, detectedWeaponName = true, "S686"
                                        elseif string.find(nameLower, "s1897") then isMatchedWeapon, detectedWeaponName = true, "S1897"
                                        elseif string.find(nameLower, "s12k") then isMatchedWeapon, detectedWeaponName = true, "S12K"
                                        elseif string.find(nameLower, "dbs") then isMatchedWeapon, detectedWeaponName = true, "DBS"
                                        elseif string.find(nameLower, "o12") or string.find(nameLower, "origin") then isMatchedWeapon, detectedWeaponName = true, "Origin 12"
                                        elseif string.find(nameLower, "crossbow") then isMatchedWeapon, detectedWeaponName = true, "Crossbow"
                                        elseif string.find(nameLower, "deagle") then isMatchedWeapon, detectedWeaponName = true, "Deagle"
                                        elseif string.find(nameLower, "flare") then isMatchedWeapon, detectedWeaponName = true, "Flare"
                                        end
                                    end
                                    local shouldShowWeapon = false
                                    if isMatchedWeapon then
                                        if detectedWeaponName == "M416" and _G.BNTMODConfig.Weapon_M416 then shouldShowWeapon = true end
                                        if detectedWeaponName == "AKM" and _G.BNTMODConfig.Weapon_AKM then shouldShowWeapon = true end
                                        if detectedWeaponName == "SCAR-L" and _G.BNTMODConfig.Weapon_SCAR then shouldShowWeapon = true end
                                        if detectedWeaponName == "M16A4" and _G.BNTMODConfig.Weapon_M16A4 then shouldShowWeapon = true end
                                        if detectedWeaponName == "M762" and _G.BNTMODConfig.Weapon_M762 then shouldShowWeapon = true end
                                        if detectedWeaponName == "Groza" and _G.BNTMODConfig.Weapon_Groza then shouldShowWeapon = true end
                                        if detectedWeaponName == "AUG" and _G.BNTMODConfig.Weapon_AUG then shouldShowWeapon = true end
                                        if detectedWeaponName == "QBZ" and _G.BNTMODConfig.Weapon_QBZ then shouldShowWeapon = true end
                                        if detectedWeaponName == "G36C" and _G.BNTMODConfig.Weapon_G36C then shouldShowWeapon = true end
                                        if detectedWeaponName == "FAMAS" and _G.BNTMODConfig.Weapon_FAMAS then shouldShowWeapon = true end
                                        if detectedWeaponName == "Kar98k" and _G.BNTMODConfig.Weapon_Kar98k then shouldShowWeapon = true end
                                        if detectedWeaponName == "M24" and _G.BNTMODConfig.Weapon_M24 then shouldShowWeapon = true end
                                        if detectedWeaponName == "AWM" and _G.BNTMODConfig.Weapon_AWM then shouldShowWeapon = true end
                                        if detectedWeaponName == "SKS" and _G.BNTMODConfig.Weapon_SKS then shouldShowWeapon = true end
                                        if detectedWeaponName == "SLR" and _G.BNTMODConfig.Weapon_SLR then shouldShowWeapon = true end
                                        if detectedWeaponName == "Mini14" and _G.BNTMODConfig.Weapon_Mini14 then shouldShowWeapon = true end
                                        if detectedWeaponName == "Mk14" and _G.BNTMODConfig.Weapon_Mk14 then shouldShowWeapon = true end
                                        if detectedWeaponName == "VSS" and _G.BNTMODConfig.Weapon_VSS then shouldShowWeapon = true end
                                        if detectedWeaponName == "QBU" and _G.BNTMODConfig.Weapon_QBU then shouldShowWeapon = true end
                                        if detectedWeaponName == "Mosin" and _G.BNTMODConfig.Weapon_Mosin then shouldShowWeapon = true end
                                        if detectedWeaponName == "AMR" and _G.BNTMODConfig.Weapon_AMR then shouldShowWeapon = true end
                                        if detectedWeaponName == "UMP45" and _G.BNTMODConfig.Weapon_UMP45 then shouldShowWeapon = true end
                                        if detectedWeaponName == "UZI" and _G.BNTMODConfig.Weapon_UZI then shouldShowWeapon = true end
                                        if detectedWeaponName == "Vector" and _G.BNTMODConfig.Weapon_Vector then shouldShowWeapon = true end
                                        if detectedWeaponName == "Tommy" and _G.BNTMODConfig.Weapon_Tommy then shouldShowWeapon = true end
                                        if detectedWeaponName == "Bizon" and _G.BNTMODConfig.Weapon_Bizon then shouldShowWeapon = true end
                                        if detectedWeaponName == "MP5K" and _G.BNTMODConfig.Weapon_MP5K then shouldShowWeapon = true end
                                        if detectedWeaponName == "P90" and _G.BNTMODConfig.Weapon_P90 then shouldShowWeapon = true end
                                        if detectedWeaponName == "M249" and _G.BNTMODConfig.Weapon_M249 then shouldShowWeapon = true end
                                        if detectedWeaponName == "DP-28" and _G.BNTMODConfig.Weapon_DP28 then shouldShowWeapon = true end
                                        if detectedWeaponName == "MG3" and _G.BNTMODConfig.Weapon_MG3 then shouldShowWeapon = true end
                                        if detectedWeaponName == "S686" and _G.BNTMODConfig.Weapon_S686 then shouldShowWeapon = true end
                                        if detectedWeaponName == "S1897" and _G.BNTMODConfig.Weapon_S1897 then shouldShowWeapon = true end
                                        if detectedWeaponName == "S12K" and _G.BNTMODConfig.Weapon_S12K then shouldShowWeapon = true end
                                        if detectedWeaponName == "DBS" and _G.BNTMODConfig.Weapon_DBS then shouldShowWeapon = true end
                                        if detectedWeaponName == "Origin 12" and _G.BNTMODConfig.Weapon_Origin then shouldShowWeapon = true end
                                        if detectedWeaponName == "Crossbow" and _G.BNTMODConfig.Weapon_Crossbow then shouldShowWeapon = true end
                                        if detectedWeaponName == "Deagle" and _G.BNTMODConfig.Weapon_Deagle then shouldShowWeapon = true end
                                        if detectedWeaponName == "Flare" and _G.BNTMODConfig.Weapon_Flare then shouldShowWeapon = true end
                                    end
                                    if shouldShowWeapon then table.insert(weaponList, {actor = actor, name = detectedWeaponName})
                                    else _G.NonWeaponCache[actor] = true end
                                end
                                if _G.BNTMODConfig.EspVehicleCategory and not _G.NonVehicleCache[actor] then
                                    local isMatchedVeh = false
                                    local detectedVehName = "VEHICLE"
                                    local nameLowerVeh = nil
                                    pcall(function() nameLowerVeh = string.lower(type(actor.GetName) == "function" and actor:GetName() or tostring(actor)) end)
                                    if nameLowerVeh then
                                        if string.find(nameLowerVeh, "mirado") then isMatchedVeh, detectedVehName = true, "Mirado"
                                        elseif string.find(nameLowerVeh, "dacia") then isMatchedVeh, detectedVehName = true, "Dacia"
                                        elseif string.find(nameLowerVeh, "buggy") then isMatchedVeh, detectedVehName = true, "Buggy"
                                        elseif string.find(nameLowerVeh, "uaz") then isMatchedVeh, detectedVehName = true, "UAZ"
                                        elseif string.find(nameLowerVeh, "sedan") or string.find(nameLowerVeh, "coupe") then isMatchedVeh, detectedVehName = true, "Coupe"
                                        elseif string.find(nameLowerVeh, "motorcycle") or string.find(nameLowerVeh, "bike") then isMatchedVeh, detectedVehName = true, "Motorcycle"
                                        elseif string.find(nameLowerVeh, "helicopter") then isMatchedVeh, detectedVehName = true, "Heli"
                                        elseif string.find(nameLowerVeh, "brdm") then isMatchedVeh, detectedVehName = true, "BRDM"
                                        elseif string.find(nameLowerVeh, "minibus") then isMatchedVeh, detectedVehName = true, "Minibus"
                                        elseif string.find(nameLowerVeh, "monstertruck") then isMatchedVeh, detectedVehName = true, "MonsterTruck"
                                        elseif string.find(nameLowerVeh, "pickup") or string.find(nameLowerVeh, "rony") then isMatchedVeh, detectedVehName = true, "Pickup"
                                        end
                                    end
                                    local shouldShowVeh = false
                                    if isMatchedVeh then
                                        if detectedVehName == "Mirado" and _G.BNTMODConfig.Veh_MiradoOrange then shouldShowVeh = true end
                                        if detectedVehName == "Dacia" and _G.BNTMODConfig.Veh_Dacia then shouldShowVeh = true end
                                        if detectedVehName == "Buggy" and _G.BNTMODConfig.Veh_Buggy then shouldShowVeh = true end
                                        if detectedVehName == "Coupe" and _G.BNTMODConfig.Veh_UAZ_Old then shouldShowVeh = true end
                                        if detectedVehName == "Motorcycle" and _G.BNTMODConfig.Veh_Motorcycle then shouldShowVeh = true end
                                        if detectedVehName == "Heli" and _G.BNTMODConfig.Veh_Helicopter then shouldShowVeh = true end
                                        if detectedVehName == "BRDM" and _G.BNTMODConfig.Veh_BRDM then shouldShowVeh = true end
                                        if detectedVehName == "Minibus" and _G.BNTMODConfig.Veh_Minibus then shouldShowVeh = true end
                                        if detectedVehName == "MonsterTruck" and _G.BNTMODConfig.Veh_MonsterTruck then shouldShowVeh = true end
                                        if detectedVehName == "UAZ" and _G.BNTMODConfig.Veh_UAZ then shouldShowVeh = true end
                                        if detectedVehName == "Pickup" and _G.BNTMODConfig.Veh_Pickup then shouldShowVeh = true end
                                    end
                                    if shouldShowVeh then table.insert(vehicleList, {actor = actor, name = detectedVehName})
                                    else _G.NonVehicleCache[actor] = true end
                                end
                            end
                        end
                    end
                    _G.CachedWeaponList = weaponList
                    _G.CachedVehicleList = vehicleList
                end
                if _G.CachedWeaponList then
                    for _, item in ipairs(_G.CachedWeaponList) do
                        local weapon = item.actor
                        if slua.isValid(weapon) and not weapon.bHidden then
                            local distM = 0
                            pcall(function() distM = localPlayer:GetDistanceTo(weapon) / 100 end)
                            if distM > 1.5 and distM <= 100 then
                                local text = string.format("%s [%dm]", item.name, math.floor(distM))
                                local weaponColor = {R = 0, G = 255, B = 255, A = 255}
                                local dynamicScale = math.max(0.6, 1.1 - (distM / 200))
                                MyHUD:AddDebugText(text, weapon, 1.0, {X=0, Y=0, Z=100}, {X=0, Y=0, Z=100}, weaponColor, true, false, true, nil, dynamicScale, true)
                            end
                        end
                    end
                end
                if _G.CachedVehicleList then
                    for _, item in ipairs(_G.CachedVehicleList) do
                        local vehicle = item.actor
                        if slua.isValid(vehicle) and not vehicle.bHidden then
                            local distM = 0
                            pcall(function() distM = localPlayer:GetDistanceTo(vehicle) / 100 end)
                            if distM > 3 and distM <= 150 then
                                local text = string.format("[%s] %dm", item.name, math.floor(distM))
                                local vehicleColor = {R = 255, G = 165, B = 0, A = 255}
                                local dynamicScale = math.max(0.6, 1.1 - (distM / 500))
                                MyHUD:AddDebugText(text, vehicle, 1.0, {X=0, Y=0, Z=100}, {X=0, Y=0, Z=100}, vehicleColor, true, false, true, nil, dynamicScale, true)
                            end
                        end
                    end
                end
            end
        end
    end)
end
       
    pcall(function()
        local weapon = nil
        pcall(function()
            local weaponManager = localPlayer.WeaponManagerComponent
            if Valid(weaponManager) and type(weaponManager.GetCurrentWeapon) == "function" then
                weapon = weaponManager:GetCurrentWeapon()
            end
        end)
        if not Valid(weapon) then
            if type(localPlayer.GetCurrentShootWeapon) == "function" then weapon = localPlayer:GetCurrentShootWeapon()
            elseif type(localPlayer.GetCurrentWeapon) == "function" then weapon = localPlayer:GetCurrentWeapon() end
        end
        if Valid(weapon) then
            local entities = {}
            if Valid(weapon.ShootWeaponEntity_GEN_VARIABLE) then table.insert(entities, weapon.ShootWeaponEntity_GEN_VARIABLE) end
            if Valid(weapon.ShootWeaponEntity) then table.insert(entities, weapon.ShootWeaponEntity) end
            if Valid(weapon.ShootWeaponComponent) and Valid(weapon.ShootWeaponComponent.ShootWeaponEntityComponent) then 
                table.insert(entities, weapon.ShootWeaponComponent.ShootWeaponEntityComponent) 
            end
            for _, entity in ipairs(entities) do
                local anyWeaponModOn = _G.BNTMODConfig.CustomHRecoil or _G.BNTMODConfig.CustomVRecoil or _G.BNTMODConfig.LessShake or _G.BNTMODConfig.Accuracy or _G.BNTMODConfig.Crosshair or _G.BNTMODConfig.CustomAimbot or _G.BNTMODConfig.CustomAimbotClose
                if anyWeaponModOn then
                    if not entity.OriginalStatsCached then
                        entity.OriginalStatsCached = {
                            GameDeviationFactor = entity.GameDeviationFactor,
                            GameDeviationAccuracy = entity.GameDeviationAccuracy,
                            BulletFireSpeed = entity.BulletFireSpeed,
                            ShootInterval = entity.ShootInterval,
                            BaseDamage = entity.BaseDamage,
                            AccessoriesHRecoilFactor = entity.AccessoriesHRecoilFactor,
                            AccessoriesVRecoilFactor = entity.AccessoriesVRecoilFactor,
                            RecoilKick = entity.RecoilKick,
                            RecoilKickADS = entity.RecoilKickADS,
                            AnimationKick = entity.AnimationKick
                        }
                    end
                    if _G.BNTMODConfig.CustomHRecoil then entity.AccessoriesHRecoilFactor = _G.BNTMODState.CustomTextData.HRecoil or 0.3 
                    elseif _G.BNTMODConfig.LessRecoil then entity.AccessoriesHRecoilFactor = 0.3 end
                    if _G.BNTMODConfig.CustomVRecoil then entity.AccessoriesVRecoilFactor = _G.BNTMODState.CustomTextData.VRecoil or 0.3
                    elseif _G.BNTMODConfig.VerticalRecoil then entity.AccessoriesVRecoilFactor = 0.3 end
                    if _G.BNTMODConfig.LessShake then entity.RecoilKickADS = 0.0 end
                    if _G.BNTMODConfig.Accuracy then entity.GameDeviationAccuracy = 0.0 end
                    if _G.BNTMODConfig.Crosshair then entity.GameDeviationFactor = 0.0 end
                    entity.BNTMODWeaponModsActive = true
                elseif entity.BNTMODWeaponModsActive then
                    if entity.OriginalStatsCached then
                        local orig = entity.OriginalStatsCached
                        entity.GameDeviationFactor = orig.GameDeviationFactor
                        entity.GameDeviationAccuracy = orig.GameDeviationAccuracy
                        entity.BulletFireSpeed = orig.BulletFireSpeed
                        entity.ShootInterval = orig.ShootInterval
                        entity.BaseDamage = orig.BaseDamage
                        entity.AccessoriesHRecoilFactor = orig.AccessoriesHRecoilFactor
                        entity.AccessoriesVRecoilFactor = orig.AccessoriesVRecoilFactor
                        entity.RecoilKick = orig.RecoilKick
                        entity.RecoilKickADS = orig.RecoilKickADS
                        entity.AnimationKick = orig.AnimationKick
                    end
                    entity.BNTMODWeaponModsActive = false
                end
            end
        end
    end)

    pcall(function()
        local allCharacters = {}
        if GameplayData.GetAllPlayerCharacters then allCharacters = GameplayData.GetAllPlayerCharacters()
        elseif GameplayData.GameCharacters then for _, char in pairs(GameplayData.GameCharacters) do table.insert(allCharacters, char) end end
        
        local currentValidKeys = {}
        for _, enemy in pairs(allCharacters) do
            if Valid(enemy) and enemy ~= localPlayer then currentValidKeys[GetSafeEnemyKey(enemy)] = true end
        end
        for key, data in pairs(_G.BNTMODState.EnemyMarks) do
            if not currentValidKeys[key] then
                SafeRemoveMark(data.radarMark); SafeRemoveMark(data.hpMark); SafeRemoveMark(data.distMark)
                if _G.AimTouchVisCache and _G.AimTouchVisCache[key] then _G.AimTouchVisCache[key] = nil end
                data.enemy = nil
                data.CachedMeshes = nil
                _G.BNTMODState.EnemyMarks[key] = nil
            end
        end

        local realCount = 0
        local aiCount = 0
        local mLoc = nil
        pcall(function() if type(localPlayer.K2_GetActorLocation) == "function" then mLoc = localPlayer:K2_GetActorLocation() end end)

        for _, enemy in pairs(allCharacters) do
            if Valid(enemy) and enemy ~= localPlayer and enemy.TeamID ~= localPlayer.TeamID then
                local bIsReallyDead = false
                pcall(function()
                    if type(enemy.IsDead) == "function" then bIsReallyDead = enemy:IsDead()
                    elseif enemy.bIsDead ~= nil then bIsReallyDead = enemy.bIsDead
                    elseif enemy.bIsDeadFlag ~= nil then bIsReallyDead = enemy.bIsDeadFlag end
                    if enemy.HealthStatus ~= nil and enemy.HealthStatus == 2 then bIsReallyDead = true end
                end)

                local eKey = GetSafeEnemyKey(enemy)
                _G.BNTMODState.EnemyMarks[eKey] = _G.BNTMODState.EnemyMarks[eKey] or { enemy = enemy }
                local markData = _G.BNTMODState.EnemyMarks[eKey]
                markData.enemy = enemy 

                if not bIsReallyDead then
                    if markData.lastEnemyActor ~= enemy then
                        if markData.hpMark then SafeRemoveMark(markData.hpMark); markData.hpMark = nil end
                        if markData.distMark then SafeRemoveMark(markData.distMark); markData.distMark = nil end
                        if markData.radarMark then SafeRemoveMark(markData.radarMark); markData.radarMark = nil end
                        markData.lastEnemyActor = enemy
                        markData.LastFrameUIState = nil
                    end
                    
                    local eMesh = nil
                    pcall(function() eMesh = enemy.Mesh or (type(enemy.getAvatarComponent2) == "function" and enemy:getAvatarComponent2() or nil) end)
                    local aLoc = nil
                    pcall(function() if type(enemy.K2_GetActorLocation) == "function" then aLoc = enemy:K2_GetActorLocation() end end)
                    
                    CheckIsAI(enemy, markData)

                    -- ColorBodyNew
                    if _G.BNTMODConfig.ColorBodyNew then 
                        ApplyColorBodyNew(enemy, markData)
                    else
                        UndoColorBodyNew(enemy, markData)
                    end

                    local distM = 0
                    pcall(function() distM = localPlayer:GetDistanceTo(enemy) / 100 end)

                    if distM <= ESP_MAX_DIST then
                        local currentHp, maxHp = 100, 100
                        local showFrameUI = _G.BNTMODConfig.EspVip or _G.BNTMODConfig.EspVipPro
                    if showFrameUI then
                        pcall(function()
                            if enemy.Health then currentHp = enemy.Health elseif type(enemy.GetHealth) == "function" then currentHp = enemy:GetHealth() end
                            if enemy.HealthMax then maxHp = enemy.HealthMax elseif type(enemy.GetHealthMax) == "function" then maxHp = enemy:GetHealthMax() end
                        end)
                        if maxHp <= 0 then maxHp = 100 end
                    end
                    local hpRatio = currentHp / maxHp

                    if _G.BNTMODConfig.EspAntenna then
                        pcall(function()
                            local MyHUD = Cached_MyHUD
                            if Valid(MyHUD) and distM <= 400 then
                                local loopCount = 8  
                                local zStep = 1000     
                                local baseZ = 105     
                                local topZ = baseZ + (loopCount * zStep)
                                for i = 1, loopCount do
                                    local zOffset = baseZ + (i * zStep)
                                    MyHUD:AddDebugText("|", enemy, 0.06,
                                        {X=0, Y=0, Z=zOffset}, {X=0, Y=0, Z=zOffset},
                                        C_GREEN, true, false, true, nil, 1.2, true)
                                end
                                MyHUD:AddDebugText("I", enemy, 0.06,
                                        {X=0, Y=0, Z=topZ + 60}, {X=0, Y=0, Z=topZ + 60},
                                        C_GREEN, true, false, true, nil, 1.5, true)
                            end
                        end)
                    end

                        if _G.BNTMODConfig.Esp6 then
                            pcall(function()
                                local curTime = os.clock()
                                if markData.LastEsp6Time == nil or (curTime - markData.LastEsp6Time) >= ESP6_UPDATE_INTERVAL then
                                    markData.LastEsp6Time = curTime
                                    local MyHUD = Cached_MyHUD
                                    if Valid(MyHUD) and Valid(eMesh) and aLoc then
                                        if distM <= 150 then
                                            if type(eMesh.GetSocketLocation) == "function" then
                                                local boneList = (distM > BONE_LOD_DIST) and GLOBAL_BONE_LIST_LOW or GLOBAL_BONE_LIST
                                                for _, bName in ipairs(boneList) do
                                                    local wLoc = eMesh:GetSocketLocation(bName)
                                                    if wLoc then
                                                        local offset = {X = wLoc.X - aLoc.X, Y = wLoc.Y - aLoc.Y, Z = wLoc.Z - aLoc.Z}
                                                        local mark = "▪"
                                                        local fixedSize = 0.25 
                                                        local color = C_CYAN
                                                        if bName == "head" then mark = "●"; fixedSize = 0.45; color = C_RED
                                                        elseif bName == "pelvis" or bName == "neck_01" then mark = "▪"; fixedSize = 0.35; color = C_YELLOW end
                                                        MyHUD:AddDebugText(mark, enemy, 0.06, offset, offset, color, true, false, true, nil, fixedSize, true)
                                                    end
                                                end
                                            end
                                        end
                                    end
                                end
                            end)
                        end

                        if _G.BNTMODConfig.Esp7 then
                            local myTeamId = localPlayer.TeamID or localPlayer:GetTeamID() or 0
                            local targetTeamId = enemy.TeamID or enemy:GetTeamID() or 0
                            if targetTeamId ~= myTeamId then
                                local isAI = markData.AK_IS_BOT or false
                                if isAI then aiCount = aiCount + 1 else realCount = realCount + 1 end
                            end
                        end

                    if showFrameUI then
                        pcall(function()
                            local SecurityCommonUtils = Cached_SecurityCommonUtils
                            local show = true
                            if enemy.HealthStatus and SecurityCommonUtils and SecurityCommonUtils.IsHealthStatusAlive then 
                                if not SecurityCommonUtils.IsHealthStatusAlive(enemy.HealthStatus) then show = false end
                            end
                            if show and mLoc then
                                if aLoc and SecurityCommonUtils and SecurityCommonUtils.IsVector then
                                    if SecurityCommonUtils.IsVector(aLoc) and SecurityCommonUtils.IsVector(mLoc) then
                                        if aLoc.Z >= 150000 or FVector.Dist2D(mLoc, aLoc) > 50000 then show = false end
                                    end
                                end
                            end
                            if show then
                                if enemy.Replay_IsEnemyFrameUIExisted and not enemy:Replay_IsEnemyFrameUIExisted() then enemy:Replay_CreateEnemyFrameUI(true, true) end
                                if enemy.Replay_SetVisiableOfFrameUI then enemy:Replay_SetVisiableOfFrameUI(true) end
                                if enemy.Replay_UpdateEnemyFrameUI then enemy:Replay_UpdateEnemyFrameUI(hpRatio) end
                                
                                local uiComp = enemy.EnemyFrameUI or (type(enemy.GetEnemyFrameUI) == "function" and enemy:GetEnemyFrameUI())
                                if Valid(uiComp) then
                                    if markData.LastFrameUIState ~= "VISIBLE" then
                                        if type(uiComp.SetVisibility) == "function" then uiComp:SetVisibility(0) end
                                        if type(uiComp.SetHiddenInGame) == "function" then uiComp:SetHiddenInGame(false) end
                                        markData.LastFrameUIState = "VISIBLE"
                                    end
                                end
                            end
                        end)
                    else
                        pcall(function()
                            if enemy.Replay_SetVisiableOfFrameUI then enemy:Replay_SetVisiableOfFrameUI(false) end
                            local uiComp = enemy.EnemyFrameUI or (type(enemy.GetEnemyFrameUI) == "function" and enemy:GetEnemyFrameUI())
                            if Valid(uiComp) then
                                if markData.LastFrameUIState ~= "HIDDEN" then
                                    if type(uiComp.SetVisibility) == "function" then uiComp:SetVisibility(2) end
                                    if type(uiComp.SetHiddenInGame) == "function" then uiComp:SetHiddenInGame(true) end
                                    markData.LastFrameUIState = "HIDDEN"
                                end
                            end
                        end)
                    end

                        if _G.BNTMODConfig.EspVipPro then
                            pcall(function()
                                local hud = Cached_MyHUD
                                if not (Valid(hud) and hud.AddDebugText) then return end
                                local hp = enemy.Health or 100
                                local maxHp = enemy.HealthMax or 100
                                local isKnock = (hp <= 0 or enemy.HealthStatus == 1)
                                local hpPercent = isKnock and 0 or (hp / maxHp)
                                local pctValue = math.floor(hpPercent * 100 + 0.5)
                                local pName = ""
                                if _G.BNTMODConfig.EspName then pName = enemy.PlayerName or enemy.PlayerNamePublic or "Enemy" end
                                local bIsVisible = false
                                if pc and type(pc.LineOfSightTo) == "function" then bIsVisible = pc:LineOfSightTo(enemy) end
                                local textColor = {R=255, G=255, B=255, A=255}
                                if isKnock then textColor = {R=0, G=0, B=255, A=255}
                                else textColor = bIsVisible and {R=0, G=255, B=0, A=255} or {R=255, G=0, B=0, A=255} end
                                local label = ""
                                if isKnock then label = (pName ~= "" and string.format("%s [♿]", pName) or "♿")
                                else
                                    if pName ~= "" then label = string.format("%s ▶ %.0f%%", pName, pctValue)
                                    else label = string.format("▶ %.0f%%", pctValue) end
                                end
                                hud:AddDebugText(label, enemy, 0.2, {X=0, Y=0, Z=120}, {X=0, Y=0, Z=120}, textColor, true, false, true, nil, 1.0, true)
                            end)
                        end

                        if _G.BNTMODConfig.EspName and not _G.BNTMODConfig.EspVipPro then
                            pcall(function()
                                local hud = Cached_MyHUD
                                if not (Valid(hud) and hud.AddDebugText) then return end
                                local pName = enemy.PlayerName or enemy.PlayerNamePublic or "Enemy"
                                if pName == "" then return end
                                local isKnock = (enemy.Health or 100) <= 0 or enemy.HealthStatus == 1
                                local bIsVisible = true
                                pcall(function()
                                    if pc and type(pc.LineOfSightTo) == "function" then bIsVisible = pc:LineOfSightTo(enemy) end
                                end)
                                local nameColor = {R=255, G=255, B=255, A=255}
                                if isKnock then nameColor = {R=0, G=0, B=255, A=255}
                                else nameColor = bIsVisible and {R=0, G=255, B=0, A=255} or {R=255, G=0, B=0, A=255} end
                                hud:AddDebugText(pName, enemy, 0.2, {X=0, Y=0, Z=120}, {X=0, Y=0, Z=120}, nameColor, true, false, true, nil, 1.0, true)
                            end)
                        end

                        if _G.BNTMODConfig.EspVip then
                            if markData.hpMark == nil then markData.hpMark = SafeAddMark(1006, FVector(0,0,0), 0, "", 4, enemy) end
                            if markData.distMark == nil then markData.distMark = SafeAddMark(9999, FVector(0,0,0), 0, "", 4, enemy) end
                        else
                            if markData.hpMark then SafeRemoveMark(markData.hpMark); markData.hpMark = nil end
                            if markData.distMark then SafeRemoveMark(markData.distMark); markData.distMark = nil end
                        end
                        if _G.BNTMODConfig.EspRadar then
                            if not markData.radarMark or markData.radarMark == 0 then 
                                markData.radarMark = SafeAddMark(8888, FVector(0,0,0), 0, "", 4, enemy) 
                            end
                        else
                            if markData.radarMark and markData.radarMark ~= 0 then SafeRemoveMark(markData.radarMark); markData.radarMark = nil end
                        end
                    end
                else
                    if not markData.IsCleanedUp then
                        SafeRemoveMark(markData.radarMark); markData.radarMark = nil
                        SafeRemoveMark(markData.hpMark); markData.hpMark = nil
                        SafeRemoveMark(markData.distMark); markData.distMark = nil
                        markData.IsCleanedUp = true
                    end
                end
            end
        end

        if _G.BNTMODConfig.Esp7 then
            pcall(function()
                local MyHUD = Cached_MyHUD
                if Valid(MyHUD) then
                    local totalEnemy = realCount + aiCount
                    if totalEnemy > 0 then
                        local text = string.format("ENEMY (P: %d | B: %d)", realCount, aiCount)
                        MyHUD:AddDebugText(text, localPlayer, 1.2, {X=0, Y=0, Z=150}, {X=0, Y=0, Z=150}, {R=255, G=255, B=255, A=255}, true, false, true, nil, 1.0, true)
                    else
                        MyHUD:AddDebugText("( CLEAR ENEMY VIP )", localPlayer, 1.2, {X=0, Y=0, Z=150}, {X=0, Y=0, Z=150}, {R=0, G=255, B=0, A=255}, true, false, true, nil, 1.0, true)
                end                              -- ✅ if totalEnemy ကို ပိတ်
        end                                  -- ✅ if Valid(MyHUD) ကို ပိတ်
    end)                                     -- ✅ pcall function ကို ပိတ်
end

        if _G.BNTMODConfig.EspStatic then
            pcall(function()
                local MyHUD = Cached_MyHUD
                if not Valid(MyHUD) then return end

                -- ESP ENEMY COUNT
                if _G.BNTMODConfig.EspEnemyCount then
                    local function GetRainbowColor()
                        local time = os.clock()
                        local r = math.sin(time * 0.8) * 0.5 + 0.5
                        local g = math.sin(time * 0.8 + 2.094) * 0.5 + 0.5
                        local b = math.sin(time * 0.8 + 4.188) * 0.5 + 0.5
                        return { R = math.floor(r * 255), G = math.floor(g * 255), B = math.floor(b * 255), A = 255 }
                    end

                    local myTeamId = localPlayer.TeamID or localPlayer:GetTeamID() or 0
                    local myPos = localPlayer:K2_GetActorLocation()
                    local maxDist = 35000
                    local realCount = 0
                    local aiCount = 0

                    for _, tPawn in pairs(allCharacters) do
                        if slua.isValid(tPawn) and tPawn ~= localPlayer then
                            local targetTeamId = tPawn.TeamID or tPawn:GetTeamID() or 0
                            if targetTeamId ~= myTeamId then
                                local enemyPos = tPawn:K2_GetActorLocation()
                                if enemyPos then
                                    local dx = enemyPos.X - myPos.X
                                    local dy = enemyPos.Y - myPos.Y
                                    local dz = enemyPos.Z - myPos.Z
                                    local dist = math.sqrt(dx*dx + dy*dy + dz*dz)
                                    if dist <= maxDist then
                                        local isAI = false
                                        if tPawn.bIsAI == true or tPawn.IsAI == true then isAI = true end
                                        if not isAI then
                                            local pState = tPawn.PlayerState or (type(tPawn.GetPlayerState) == "function" and tPawn:GetPlayerState())
                                            if slua.isValid(pState) then
                                                if pState.bIsABot == true or pState.bIsBot == true then isAI = true end
                                                local playerID = pState.PlayerId or pState.PlayerID
                                                if playerID and (playerID == 0 or playerID < 10000) then isAI = true end
                                                local exactPing = pState.ExactPing or pState.Ping
                                                if exactPing and exactPing == 0 then isAI = true end
                                            else isAI = true end
                                        end
                                        if isAI then aiCount = aiCount + 1 else realCount = realCount + 1 end
                                    end
                                end
                            end
                        end
                    end

                    local color = GetRainbowColor()
                    local totalEnemy = realCount + aiCount
                    local text = totalEnemy > 0 and string.format("❮ ENEMY : %d ❯", totalEnemy) or " ❮ CLEAR ENEMY || @GFEyollo❯"
                    MyHUD:AddDebugText(text, localPlayer, 1.05, {X=0, Y=0, Z=200}, {X=0, Y=0, Z=200}, color, true, false, true, nil, 1.2, true)
                end

                -- ESP WEAPON & STATUS ENEMY
                if _G.BNTMODConfig.EspWeaponStatus then
                    local ui_util = require("client.common.ui_util")
                    local viewportSize = ui_util and ui_util.GetViewportSize()
                    if viewportSize then
                        local centerX = viewportSize.X * 0.5
                        local centerY = viewportSize.Y * 0.5
                        local FOV_RADIUS = (10 / 100.0) * (viewportSize.X / 2.0)
                        local FVector2D = import("Vector2D")
                        local bestTarget = nil
                        local bestDist = 999999

                        for _, enemy in pairs(allCharacters) do
                            if Valid(enemy) and enemy ~= localPlayer and enemy.TeamID ~= localPlayer.TeamID then
                                local ePos = enemy:K2_GetActorLocation()
                                if ePos then
                                    local screen = FVector2D()
                                    if pc:ProjectWorldLocationToScreen(ePos, screen, false) and screen.X > 0 and screen.Y > 0 then
                                        local dx = screen.X - centerX
                                        local dy = screen.Y - centerY
                                        local distScreen = math.sqrt(dx*dx + dy*dy)
                                        if distScreen <= FOV_RADIUS then
                                            local dist3D = localPlayer:GetDistanceTo(enemy)
                                            if dist3D < bestDist then
                                                bestDist = dist3D
                                                bestTarget = enemy
                                            end
                                        end
                                    end
                                end
                            end
                        end

                        if Valid(bestTarget) then
                            local distM = math.floor(bestDist / 100)
                            local hp = bestTarget.Health or 100
                            local maxHp = bestTarget.HealthMax or 100
                            local hpPercent = maxHp > 0 and math.floor((hp / maxHp) * 100) or 0
                            local isKnock = (hp <= 0 or bestTarget.HealthStatus == 1)
                            
                            local weaponName = "Bare Hands"
                            local eWeapon = nil
                            if bestTarget.CurrentWeapon then eWeapon = bestTarget.CurrentWeapon
                            elseif type(bestTarget.GetCurrentWeapon) == "function" then eWeapon = bestTarget:GetCurrentWeapon()
                            elseif bestTarget.WeaponManagerComponent then eWeapon = bestTarget.WeaponManagerComponent.CurrentWeaponReplicated end
                            if Valid(eWeapon) and type(eWeapon.GetWeaponName) == "function" then weaponName = eWeapon:GetWeaponName() end

                            local statusText = isKnock and " [K]" or ""
                            local text = string.format("%s | %dm | %d%% HP%s", weaponName, distM, hpPercent, statusText)
                            MyHUD:AddDebugText(text, bestTarget, 0.15, {X=0, Y=0, Z=-50}, {X=0, Y=0, Z=-50}, C_YELLOW, true, false, true, nil, 0.8, true)
                        end
                    end
                end
            end)
        end
    end)
end

_G.BNTMODState.LoopToken = (_G.BNTMODState.LoopToken or 0) + 1 
local myToken = _G.BNTMODState.LoopToken

local function FastTick() 
    if isExpired then 
        if not _G.BNTMODNotifiedExpire then
            Notify("MOD HAS EXPIRED! PLEASE CONTACT ADMIN TO RENEW!\nTelegram @GFEyollo")
            _G.BNTMODNotifiedExpire = true
        end
        return 
    end
    if myToken ~= _G.BNTMODState.LoopToken then return end
    pcall(MainLoop) 
    local okTicker, ticker = pcall(require, "common.time_ticker") 
    if okTicker and ticker and ticker.AddTimerOnce then 
        ticker.AddTimerOnce(LOOP_INTERVAL, FastTick)
    end 
end

local aimbotToken = 0
local function FastAimbotTick()
    if isExpired then return end
    if aimbotToken ~= _G.BNTMODState.AimbotLoopToken then return end
    pcall(function()
        if _G.BNTMODConfig.AimTouchEnable then _G.AimTouch() end
    end)
    local okTicker, ticker = pcall(require, "common.time_ticker")
    if okTicker and ticker and ticker.AddTimerOnce then
        ticker.AddTimerOnce(AIMBOT_INTERVAL, FastAimbotTick)
    end
end

if not isExpired then
    FastTick() 
    _G.BNTMODState.AimbotLoopToken = (_G.BNTMODState.AimbotLoopToken or 0) + 1
    aimbotToken = _G.BNTMODState.AimbotLoopToken
    local okTicker, ticker = pcall(require, "common.time_ticker")
    if okTicker and ticker and ticker.AddTimerOnce then
        ticker.AddTimerOnce(0.1, FastAimbotTick)
    end
    Notify("Contact @GFEyollo")
else
    FastTick() 
end

local function InitAllModSystems()
    if isExpired then return end 

    pcall(function()
        if _G.StartBypass_VIP_v3 then _G.StartBypass_VIP_v3() end
    end)
    local GameplayData = package.loaded["GameLua.GameCore.Data.GameplayData"] or require("GameLua.GameCore.Data.GameplayData")
    if not GameplayData then return end
    pcall(function()
        local LocalPlayer = GameplayData.GetPlayerCharacter and GameplayData.GetPlayerCharacter()
        if slua.isValid(LocalPlayer) then
            if LocalPlayer.bHasShownDevNotice == nil then
                LocalPlayer.bHasShownDevNotice = false 
                LocalPlayer.bHasShownExpiredNotice = false 
                LocalPlayer.bIsDeadFlag = false
            end
        end
    end)
end

if not isExpired then
    pcall(function() require("common.time_ticker").AddTimerOnce(0.5, InitAllModSystems) end)
end

local classAvailable, class = pcall(require, "class")
local combineAvailable, combineClass = pcall(require, "combine_class")
if not classAvailable or not combineAvailable then
    return BRPlayerCharacterBase
end
local CCharacterBase = require("GameLua.GameCore.Framework.CharacterBase")
local CBRPlayerCharacterBase = class(CCharacterBase, nil, BRPlayerCharacterBase)
return combineClass.DeclareFeature(CBRPlayerCharacterBase, {
  { SkyTransition = "GameLua.Mod.BaseMod.Gameplay.Feature.SkyControl.PlayerCharacterSkyTransitionFeature" },
  { CarryDeadBoxFeature = "GameLua.Mod.Library.GamePlay.Feature.CarryDeadBoxFeature" },
  { SpecialSuitFeature = "GameLua.Mod.Library.GamePlay.Feature.SpecialSuitFeature" },
  { TeleportPawnFeature = "GameLua.Mod.Library.GamePlay.Feature.TeleportPawnFeature" },
  { LifterControl = "GameLua.Mod.BaseMod.Gameplay.Feature.Player.CharacterLifterControlFeature" },
  { FinalKillEffect = "GameLua.Mod.BaseMod.Gameplay.Feature.Player.PlayerCharacterFinalKillEffectFeature" },
  { CampFeature = "GameLua.Mod.BaseMod.GamePlay.Feature.Camp.PlayerCharacterCampFeature" },
  { BuildSkateFeature = "GameLua.Mod.BaseMod.GamePlay.Feature.PlayerCharacterBuildVehicleFeature" },
  { CommonBornlandTransformFeature = "GameLua.Mod.BaseMod.GamePlay.Feature.HeroPropFeature.CommonBornlandTransformFeature" },
  { ParachuteFormation = "GameLua.Mod.BaseMod.GamePlay.Feature.ParachuteFormationFeature" }
}, "BRPlayerCharacterBase")