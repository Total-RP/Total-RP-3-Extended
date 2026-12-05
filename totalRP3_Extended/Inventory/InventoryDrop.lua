-- Copyright The Total RP 3 Extended Authors
-- SPDX-License-Identifier: Apache-2.0

local Globals, Utils = TRP3_API.globals, TRP3_API.utils;
local EMPTY = Globals.empty;
local Communications = AddOn_TotalRP3.Communications;
local type, tremove = type, tremove;
local tinsert, assert, strtrim, tostring, wipe, pairs, sqrt, tonumber = tinsert, assert, strtrim, tostring, wipe, pairs, sqrt, tonumber;
local getClass, isContainerByClassID = TRP3_API.extended.getClass, TRP3_API.inventory.isContainerByClassID;
local loc = TRP3_API.loc;
local getItemLink = TRP3_API.inventory.getItemLink;
local setTooltipForSameFrame = TRP3_API.ui.tooltip.setTooltipForSameFrame;
local broadcast = Communications.broadcast;

local dropFrame, stashEditFrame, stashFoundFrame = TRP3_DropSearchFrame, TRP3_StashEditFrame, TRP3_StashFoundFrame;
local callForStashRefresh;
local dropData, stashesData;

local UnitPosition = TRP3_API.extended.getUnitPositionSafe;

--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*
-- Drop
--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*

local function dropCommon(lootInfo)
	-- Proper coordinates
	local posY, posX, posZ = UnitPosition("player");

	-- We still need map position for potential marker placement
	local mapID = AddOn_TotalRP3.Map.getPlayerMapID();
	local mapX, mapY = AddOn_TotalRP3.Map.getPlayerCoordinates();

	-- Pack the data
	local groundData = {
		posY = posY,
		posX = posX,
		posZ = posZ,
		uiMapID = mapID,
		mapX = mapX,
		mapY = mapY,
		item = {}
	};
	Utils.table.copy(groundData.item, lootInfo);
	groundData.item.count = groundData.item.count or 1;
	tinsert(dropData, groundData);
end

function TRP3_API.inventory.dropItemDirect(slotInfo)
	if AddOn_TotalRP3.Map.getPlayerCoordinates() then
		dropCommon(slotInfo);
		local count = slotInfo.count or 1;
		local link = getItemLink(getClass(slotInfo.id));
		Utils.message.displayMessage(loc.DR_DROPED:format(link, count));
	else
		Utils.message.displayMessage(loc.DR_DROP_ERROR_INSTANCE, Utils.message.type.ALERT_MESSAGE);
	end
end

function TRP3_API.inventory.dropLoot(lootID)
	local loot = TRP3_API.inventory.getLoot(lootID);
	if loot then
		for _, lootItem in pairs(loot.IT or EMPTY) do
			TRP3_API.inventory.dropItemDirect(lootItem);
		end
	end
end

function TRP3_API.inventory.dropItem(container, slotID, initialSlotInfo)
	if slotID and container and isContainerByClassID(container.id) and container.content[slotID] then
		local slotInfo = container.content[slotID];
		-- Check that nothing has changed
		if slotInfo == initialSlotInfo then
			TRP3_API.inventory.dropItemDirect(slotInfo);

			-- Remove from inv
			TRP3_API.inventory.removeSlotContent(container, slotID, initialSlotInfo);
		end
	end
end

--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*
-- Loot
--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*

local MAX_SEARCH_DISTANCE = 15;
local searchForItems;

local function isInRadius(maxDistance, posY, posX, myPosY, myPosX)
	local distance = sqrt((posY - myPosY) ^ 2 + (posX - myPosX) ^ 2);
	return distance <= maxDistance, distance;
end

local function onLooted()
	for index, drop in pairs(dropData) do
		if drop.item.count <= 0 then
			wipe(dropData[index]);
			dropData[index] = nil;
		end
	end
end

function searchForItems()
	-- Proper coordinates
	local posY, posX = UnitPosition("player");
	local mapID = C_Map.GetBestMapForUnit("player");

	local searchResults = {};
	for _, drop in pairs(dropData) do
		if drop.uiMapID == mapID then
			local inRadius = isInRadius(MAX_SEARCH_DISTANCE, posY, posX, drop.posY or 0, drop.posX or 0);
			if inRadius then
				-- Show loot
				tinsert(searchResults, drop);
			end
		end
	end

	if #searchResults > 0 then
		local loot = {
			IT = {},
			BA = {
				IC = "icon_treasuremap",
			}
		}
		local total = 0;
		for index, result in pairs(searchResults) do
			loot.IT[tostring(index)] = result.item;
			total = total + (result.item.count or 1);
		end
		loot.BA.NA = loc.DR_RESULTS:format(total);
		TRP3_API.inventory.presentLoot(loot, onLooted, nil, function()
			local posY2, posX2 = UnitPosition("player");
			local isInRad = isInRadius(MAX_SEARCH_DISTANCE / 2, posY, posX, posY2, posX2);
			if not isInRad then
				Utils.message.displayMessage(loc.LOOT_DISTANCE, 4);
			end
			return isInRad;
		end, onLooted);
	else
		Utils.message.displayMessage(loc.DR_NOTHING, 4);
	end
end

TRP3_API.inventory.searchForItems = searchForItems;

function TRP3_API.inventory.dropOrDestroy(itemClass, callbackDestroy, callbackDrop)
	StaticPopupDialogs["TRP3_DROP_ITEM"].text = string.gsub(loc.DR_POPUP_ASK:format(TRP3_API.inventory.getItemLink(itemClass)), "%%","%%%%");
	local dialog = StaticPopup_Show("TRP3_DROP_ITEM");
	if dialog then
		dialog:ClearAllPoints();
		dialog:SetPoint("CENTER", UIParent, "CENTER");
	end
	dropFrame.callbackDestroy = callbackDestroy;
	dropFrame.callbackDrop = callbackDrop;
end

--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*
-- Stashes
--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*

local stEtN = Utils.str.emptyToNil;
local showStash;
local stashContainer;
local createRefreshOnFrame = TRP3_API.ui.frame.createRefreshOnFrame;

local iconHandler = function(icon)
	TRP3_IconUtil.SetTextureToIcon(stashEditFrame.icon.Icon, icon);
	stashEditFrame.icon.selectedIcon = TRP3_IconUtil.SerializeIcon(icon);
end

local function openStashEditor(stashIndex)
	TRP3_IconBrowserFrame:Hide();
	stashEditFrame.stashIndex = stashIndex;
	if stashIndex then
		stashEditFrame.title:SetText(loc.DR_STASHES_EDIT);
		local stash = stashesData[stashIndex] or EMPTY;
		stashEditFrame.name:SetText(stash.BA and stash.BA.NA or loc.DR_STASHES_NAME);
		iconHandler(stash.BA and stash.BA.IC or "temp");
		stashEditFrame.hidden:SetChecked(stash.BA.NS or false);
	else
		stashEditFrame.title:SetText(loc.DR_STASHES_CREATE);
		stashEditFrame.name:SetText(loc.DR_STASHES_NAME);
		iconHandler("temp");
		stashEditFrame.hidden:SetChecked(false);
	end
	stashEditFrame:Show();
end

local function saveStash()
	local stash;
	local index = stashEditFrame.stashIndex;
	if index then
		stash = stashesData[index];
	end
	local isNewStash;
	if not stash then
		stash = {
			BA = {},
			item = {},
			CR = TRP3_API.globals.player_id
		};
		tinsert(stashesData, stash);
		index = #stashesData;
		isNewStash = true;
	end
	stash.BA.IC = stashEditFrame.icon.selectedIcon or "TEMP";
	stash.BA.NA = stEtN(strtrim(stashEditFrame.name:GetText():sub(1, 50))) or loc.DR_STASHES_NAME;
	stash.BA.NS = stashEditFrame.hidden:GetChecked();

	-- Proper coordinates
	local posY, posX, posZ = UnitPosition("player");
	local mapID = AddOn_TotalRP3.Map.getPlayerMapID();
	local mapX, mapY = AddOn_TotalRP3.Map.getPlayerCoordinates();

	-- If it's not a new stash, we don't want to replace its position, we can always consider a "move stash" option later
	if isNewStash and posX and posY then
		stash.posX = posX;
		stash.posY = posY;
		stash.posZ = posZ;
		stash.uiMapID = mapID;
		stash.mapX = mapX;
		stash.mapY = mapY;
	end
	stash.id = Utils.str.id();

	stashEditFrame:Hide();

	showStash(stash, index);
end

function showStash(stashInfo, stashIndex, sharedData)
	if stashInfo then
		TRP3_IconUtil.SetTextureToIcon(stashContainer.Icon, stashInfo.BA.IC or "TEMP");
		stashContainer.Title:SetText((stashInfo.BA.NA or loc.DR_STASHES_NAME));

		if not sharedData or not stashContainer.sync then
			stashContainer.DurabilityText:SetText(loc.DR_STASHES_NAME);
			stashContainer.WeightText:SetText("");
			stashContainer.sync = false;
		end

		local owner = stashInfo.CR or Globals.player_id;
		local sub = "|cff00ff00" .. owner;
		if stashIndex then
			sub = sub .. "\n\n|cffffff00" .. loc.CM_CLICK .. ":|r " .. loc.CM_ACTIONS;
		end

		setTooltipForSameFrame(stashContainer.IconButton, "LEFT", 0, 5, Utils.str.icon(stashInfo.BA.IC or "TEMP") .. " " .. (stashInfo.BA.NA or loc.DR_STASHES_NAME), sub);

		local data = stashInfo.item or EMPTY;
		for index, slot in pairs(stashContainer.slots) do
			slot.slotID = tostring(index);
			slot.index = index;
			if data[index] then
				slot.info = data[index];
				slot.class = data[index].class or getClass(data[index].id);
				slot.deletable = stashIndex ~= nil;
			else
				slot.info = nil;
				slot.class = nil;
			end
			TRP3_API.inventory.containerSlotUpdate(slot);
		end

		if sharedData then
			TRP3_API.ui.tooltip.setTooltipAll(stashContainer.IconButton, "TOP", 0, 0, loc.DR_STASHES_NAME, loc.CM_CLICK .. ": " .. loc.DR_STASHES_RESYNC);
		else
			TRP3_API.ui.tooltip.setTooltipAll(stashContainer.IconButton, "TOP", 0, 0, loc.DR_STASHES_NAME, loc.CM_CLICK .. ": " .. loc.CM_ACTIONS);
		end

		stashContainer:Show();
		stashContainer:Raise();
		stashContainer.stashID = stashInfo.id;
		stashContainer.stashInfo = stashInfo;
		stashContainer.stashIndex = stashIndex;
		stashContainer.sharedData = sharedData;
	end
end

function TRP3_API.inventory.getStashIndexForStashID(stashID)
	for index, stash in pairs(stashesData) do
		if stash.id == stashID then
			return index
		end
	end
end

function TRP3_API.inventory.showStashDropdown(frame, stashInfo)
	local stashIndex = TRP3_API.inventory.getStashIndexForStashID(stashInfo.id)

	TRP3_MenuUtil.CreateContextMenu(frame, function(_, description)
		description:CreateTitle(stashInfo.BA.NA or loc.DR_STASHES_NAME);

		description:CreateButton(loc.DR_STASHES_EDIT, function()
			openStashEditor(stashIndex);
			stashContainer:Hide();
		end);

		description:CreateButton(loc.DR_STASHES_OWNERSHIP, function()
			TRP3_API.popup.showConfirmPopup(loc.DR_STASHES_OWNERSHIP_PP, function()
				stashInfo.CR = TRP3_API.globals.player_id;
			end);
		end);

		description:CreateButton(loc.DR_STASHES_REMOVE, function()
			TRP3_API.popup.showConfirmPopup(loc.DR_STASHES_REMOVE_PP, function()
				if stashIndex then
					wipe(stashesData[stashIndex]);
					tremove(stashesData, stashIndex);
					stashContainer:Hide();
					Utils.message.displayMessage(loc.DR_STASHES_REMOVED, 1);
					TRP3_API.MapDataProvider:RemoveAllData()
				end
			end);
		end);
	end);
end

local function initStashContainer()
	stashContainer = CreateFrame("Frame", "TRP3_StashContainer", UIParent, "TRP3_Container2x4Template");
	stashContainer.LockIcon:Hide();
	tinsert(UISpecialFrames, stashContainer:GetName());

	stashContainer.info = { loot = true, stash = true };
	stashContainer.DurabilityText:SetText(loc.DR_STASHES_NAME);
	stashContainer.WeightText:SetText("");
	stashContainer:RegisterForDrag("LeftButton");
	stashContainer:SetScript("OnDragStart", function(self)
		self:StartMoving();
	end);
	stashContainer:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing();
	end);
	stashContainer:SetScript("OnHide", function(self)
		self.stashInfo = nil;
		self.stashIndex = nil;
		self:Hide();
		TRP3_ItemTooltip:Hide();
	end);
	stashContainer.IconButton:SetScript("OnClick", function(self)
		if stashContainer.stashIndex then
			TRP3_API.inventory.showStashDropdown(self, stashContainer.stashInfo)
		elseif stashContainer.sharedData then
			callForStashRefresh(stashContainer.sharedData[1], stashContainer.sharedData[2]);
		end
	end);
	local checkDiscard = function(slotFrom)
		local index = slotFrom.index;
		if index and stashContainer:IsVisible() and stashContainer.stashInfo and stashContainer.stashIndex then
			local stash = stashContainer.stashInfo;
			if stash.item[index] and stash.item[index].count <= 0 then
				wipe(stash.item[index]);
				tremove(stash.item, index);
			end
			showStash(stash, stashContainer.stashIndex);
		end
	end
	stashContainer.onDiscardCallback = function(_, slotFrom)
		checkDiscard(slotFrom);
	end
	stashContainer.onLootCallback = function(_, _, slotFrom)
		checkDiscard(slotFrom);
	end

	-- Keyring textures don't exist on Forever, we'll keep the default ones there
	if WOW_PROJECT_ID ~= WOW_PROJECT_CAMELOT then
		stashContainer.Bottom:SetTexture("Interface\\ContainerFrame\\UI-Bag-Components-Keyring");
		stashContainer.Middle:SetTexture("Interface\\ContainerFrame\\UI-Bag-Components-Keyring");
		stashContainer.Top:SetTexture("Interface\\ContainerFrame\\UI-Bag-Components-Keyring");
	end

	TRP3_API.inventory.initContainerSlots(stashContainer, 2, 4, true);

	createRefreshOnFrame(stashContainer, 0.15, function(self)
		local posY, posX = UnitPosition("player");
		if (not posY or not posX) or not self.stashInfo or not isInRadius(MAX_SEARCH_DISTANCE, posY, posX, self.stashInfo.posY, self.stashInfo.posX) then
			self:Hide();
			Utils.message.displayMessage(loc.DR_STASHES_TOO_FAR, 4);
		end
	end);
end

local function doStashSlot(slotFrom, container, slotID, itemCount)
	assert(slotFrom.info, "No info from origin loot");
	assert(not slotFrom:GetParent().info.loot, "Can't stash from a loot.");

	local slotInfo = container.content[slotID];

	-- Check that nothing has changed
	if slotInfo == slotFrom.info then

		if stashContainer:IsVisible() then

			if stashContainer.stashIndex or not stashContainer.sync then
				-- Check that there is a free slot in the stash
				local stashData = stashContainer.stashInfo;
				if #stashData.item < 8 then
					slotFrom.info.count = slotFrom.info.count or 1;

					local stashedSlotInfo = {};
					Utils.table.copy(stashedSlotInfo, slotFrom.info);
					stashedSlotInfo.count = itemCount;

					tinsert(stashData.item, stashedSlotInfo);
					showStash(stashData, stashContainer.stashIndex, stashContainer.sharedData);

					Utils.message.displayMessage(loc.DR_STASHED:format(getItemLink(getClass(stashedSlotInfo.id)), itemCount));

					-- Remove from inv
					slotInfo.count = (slotInfo.count or 1) - itemCount;
					if slotInfo.count <= 0 then
						TRP3_API.inventory.removeSlotContent(container, slotID, slotInfo);
					else
						TRP3_API.inventory.recomputeAllInventory();
						TRP3_Extended:TriggerEvent(TRP3_Extended.Events.REFRESH_BAG, container);
					end
				else
					Utils.message.displayMessage(loc.DR_STASHES_FULL, Utils.message.type.ALERT_MESSAGE);
				end
			else
				Utils.message.displayMessage(loc.DR_STASHES_ERROR_SYNC, Utils.message.type.ALERT_MESSAGE);
			end
		end
	end

end

function TRP3_API.inventory.stashSlot(slotFrom, container, slotID)
	assert(slotFrom.info, "No info from origin loot");
	assert(not slotFrom:GetParent().info.loot, "Can't stash from a loot.");

	local lootInfo = slotFrom.info;
	local itemID = lootInfo.id;
	local itemCount = slotFrom.info.count or 1;
	local itemClass = getClass(itemID);

	-- You can't stash bound items
	if itemClass.BA.SB then
		Utils.message.displayMessage(ERR_DROP_BOUND_ITEM, Utils.message.type.ALERT_MESSAGE);
		return;
	end

	-- You can't stash non empty containers, to avoid uncalculable data transfer
	if TRP3_API.inventory.isContainerByClass(itemClass) and TableHasAnyEntries(slotFrom.info.content or EMPTY) then
		if not itemClass.CO.OI then
			Utils.message.displayMessage(loc.IT_CON_ERROR_TRADE, Utils.message.type.ALERT_MESSAGE);
			return;
		end
	end

	-- You can't drop item in someone else's stash (for now)
	if stashContainer.sharedData then
		Utils.message.displayMessage(loc.DR_STASHES_DROP, Utils.message.type.ALERT_MESSAGE);
		return;
	end

	if itemCount == 1 then
		doStashSlot(slotFrom, container, slotID, itemCount);
	else
		TRP3_API.popup.showNumberInputPopup(loc.DB_ADD_COUNT:format(TRP3_API.inventory.getItemLink(TRP3_API.extended.getClass(itemID))), function(value)
			value = math.min(value or 1, itemCount);
			if slotFrom and slotFrom.info and value > 0 and value <= itemCount then
				doStashSlot(slotFrom, container, slotID, value or 1);
			end
		end, nil, itemCount);
	end
end

local SEARCH_STASHES_COMMAND = "SSCM";
local STASHES_REQUEST_DURATION = 2.5;
local STASH_TOTAL_REQUEST = "STRQ";
local STASH_TOTAL_RESPONSE = "STRS";
local stashResponse = {};
local STASH_ITEM_REQUEST = "SIRQ";
local STASH_ITEM_RESPONSE = "SIRS";
local classExists = TRP3_API.extended.classExists;

function callForStashRefresh(target, stashID)
	stashContainer.DurabilityText:SetText(loc.DR_STASHES_SYNC);
	stashContainer.sync = true;
	local reservedMessageID = Communications.getNewMessageToken();
	stashContainer.WeightText:SetText("0 %");
	Communications.registerMessageTokenProgressHandler(reservedMessageID, target, function(_, total, current)
		stashContainer.WeightText:SetFormattedText("%0.2f %%", current / total * 100);
	end);
	Communications.sendObject(STASH_TOTAL_REQUEST, { reservedMessageID, stashID}, target, Communications.PRIORITIES.HIGH);
end

local function onUnstashResponse(response, sender)
	if stashContainer:IsVisible() and stashContainer.sharedData and stashContainer.sharedData[1] == sender then
		if type(response) == "table" then

			-- If we did get info
			if response.class then
				local classID = response.id;
				local class = response.class;

				-- Last check that we didn't got it in the meantime
				if not classExists(classID) or getClass(classID).MD.V < class.MD.V then
					TRP3_DB.exchange[classID] = class;
					TRP3_API.security.computeSecurity(classID, class);
					TRP3_API.extended.unregisterObject(classID);
					TRP3_API.extended.registerObject(classID, class, 0);
					TRP3_API.script.clearRootCompilation(classID);
					TRP3_API.security.registerSender(classID, sender);
					TRP3_Extended:TriggerEvent(TRP3_Extended.Events.REFRESH_BAG);
					TRP3_Extended:TriggerEvent(TRP3_Extended.Events.REFRESH_CAMPAIGN);
					TRP3_Extended:TriggerEvent(TRP3_Extended.Events.ON_OBJECT_UPDATED);
				end
			end

			-- Adds
			TRP3_API.inventory.addItem(stashContainer.toContainer, response.slot.id, response.slot, true, stashContainer.toSlot);

			-- Calls for refresh
			callForStashRefresh(stashContainer.sharedData[1], stashContainer.sharedData[2]);

		elseif response == "0" then
			TRP3_API.Log("Stash out of sync: " .. response);
			stashContainer:Hide();
			Utils.message.displayMessage(loc.DR_STASHES_ERROR_OUT_SYNC, 4);
		end
		stashContainer.sync = false;
		showStash(stashContainer.stashInfo, nil, stashContainer.sharedData);
	end
end

local function onUnstashRequest(request, sender)
	local reservedMessageID = request.rID;
	local version = request.v;
	local stashID = request.stashID;
	local slotID = tonumber(request.slotID or 0) or 0;
	local rootID = request.rootID;

	for _, stash in pairs(stashesData) do
		if slotID and stash.id == stashID then
			TRP3_API.Log("Stash found.");
			if slotID and stash.item[slotID] then
				TRP3_API.Log("Stash slot found.");
				local localData = stash.item[slotID];
				local localRootId = TRP3_API.extended.getRootClassID(localData.id);
				if rootID == localRootId then
					TRP3_API.Log("Stash item class matches.");

					local localRootClass = getClass(localRootId);
					local localVersion = localRootClass.MD.V or 0;
					local response = {
						slot = localData,
					};
					if version < localVersion then
						response.id = rootID;
						response.class = localRootClass;
					end
					Communications.sendObject(STASH_ITEM_RESPONSE, response, sender, Communications.PRIORITIES.LOW, reservedMessageID);

					-- Remove from our stash
					tremove(stash.item, slotID);

					-- Refresh our stash if we are currently showing it
					if stashContainer:IsVisible() and stashContainer.stashID == stashID and stashContainer.stashIndex then
						showStash(stashContainer.stashInfo, stashContainer.stashIndex);
					end
					return;
				end
			end
		end
	end

	Communications.sendObject(STASH_ITEM_RESPONSE, "0", sender, Communications.PRIORITIES.LOW, reservedMessageID);
end

function TRP3_API.inventory.unstashSlot(slotFrom, container2, slot2)
	assert(stashContainer:IsVisible(), "Stash is not shown.");
	assert(stashContainer.sharedData, "The stash is not a shared stash.");

	local stashID = stashContainer.sharedData[2];
	local slotID = slotFrom.index;
	local classID = slotFrom.info.id;
	local rootClassID = TRP3_API.extended.getRootClassID(classID);
	local version = 0;
	if TRP3_API.extended.classExists(rootClassID) then
		version = getClass(rootClassID).MD.V or 0;
	end

	stashContainer.toContainer = container2;
	stashContainer.toSlot = slot2;
	stashContainer.DurabilityText:SetText(loc.IT_EX_DOWNLOAD);
	stashContainer.sync = true;
	local reservedMessageID = Communications.getNewMessageToken();
	stashContainer.WeightText:SetText("0 %");
	Communications.registerMessageTokenProgressHandler(reservedMessageID, stashContainer.sharedData[1], function(_, total, current)
		stashContainer.WeightText:SetFormattedText("%0.2f %%", current / total * 100);
	end);
	Communications.sendObject(STASH_ITEM_REQUEST, {
		rID = reservedMessageID,
		stashID = stashID,
		slotID = slotID,
		rootID = rootClassID,
		v = version
	}, stashContainer.sharedData[1], Communications.PRIORITIES.HIGH);
end

local function receiveStashResponse(response)
	if type(response) == "table" and response.item then
		wipe(stashContainer.stashInfo.item);
		Utils.table.copy(stashContainer.stashInfo.item, response.item);
		stashContainer.sync = false;
		showStash(stashContainer.stashInfo, nil, stashContainer.sharedData);
	else
		TRP3_API.Log("Stash out of sync: " .. response);
		stashContainer:Hide();
		Utils.message.displayMessage(loc.DR_STASHES_ERROR_OUT_SYNC, 4);
	end
end

local function receiveStashRequest(data, sender)
	local reservedMessageID = data[1];
	local id = data[2];
	for _, stash in pairs(stashesData) do
		if stash.id == id then
			local response = {
				item = {},
			};
			Utils.table.copy(response.item, stash.item);
			for _, slot in pairs(response.item) do
				local class = getClass(slot.id);
				slot.class = {
					BA = {},
					CO = {},
					US = {},
				};
				Utils.table.copy(slot.class.BA, class.BA);
				Utils.table.copy(slot.class.CO, class.CO or EMPTY);
				Utils.table.copy(slot.class.US, class.US or EMPTY);
			end
			Communications.sendObject(STASH_TOTAL_RESPONSE, response, sender, Communications.PRIORITIES.LOW, reservedMessageID);
			return;
		end
	end
	Communications.sendObject(STASH_TOTAL_RESPONSE, "0", sender, Communications.PRIORITIES.LOW, reservedMessageID);
end

local function decorateStashSlot(slot, index)
	local stashSlotResponse = stashResponse[index];
	TRP3_API.ui.frame.setupIconButton(slot, stashSlotResponse[4] or "Temp");
	slot.Name:SetText((stashSlotResponse[3] or loc.DR_STASHES_NAME) .. "|cffff9900 (" .. (stashSlotResponse[5] or 0) .. "/8)");
	slot.InfoText:SetText("|cff00ff00" .. (stashSlotResponse[6] or stashSlotResponse[1]));
	slot.info = stashSlotResponse;
	slot:SetScript("OnClick", function(self)
		stashFoundFrame:Hide();
		local posY, posX, posZ = UnitPosition("player");
		local stashInfo = {
			id = self.info[2],
			owner = self.info[1],
			posY = posY,
			posX = posX,
			posZ = posZ,
			BA = {
				NA = self.info[3] or loc.DR_STASHES_NAME,
				IC = self.info[4] or "Temp"
			},
			item = {},
			CR = self.info[6] or self.info[1]
		}
		showStash(stashInfo, nil, self.info);
		callForStashRefresh(self.info[1], self.info[2]);
	end);
end

local function displayStashesResponse()
	local total = #stashResponse;
	if total == 0 then
		Utils.message.displayMessage(loc.DR_STASHES_NOTHING, 4);
	else
		local posY, posX = UnitPosition("player");
		stashFoundFrame.posX = posX;
		stashFoundFrame.posY = posY;
		stashFoundFrame.title:SetText(loc.DR_STASHES_FOUND:format(#stashResponse));
		stashFoundFrame:Show();
		TRP3_API.ui.list.initList(stashFoundFrame, stashResponse, stashFoundFrame.slider);
	end
end

local function startStashesRequest()
	local posY, posX = UnitPosition("player");
	local mapID = C_Map.GetBestMapForUnit("player");
	if posX and posY then
		stashFoundFrame:Hide();
		stashEditFrame:Hide();
		wipe(stashResponse);
		local cID = TRP3_API.extended.showCastingBar(STASHES_REQUEST_DURATION, 2, nil, nil, loc.DR_STASHES_SCAN, false);
		broadcast.broadcast(SEARCH_STASHES_COMMAND, TRP3_API.BroadcastMethod.World, mapID, posY, posX, cID);
		C_Timer.After(STASHES_REQUEST_DURATION, function()
			if TRP3_CastingBarFrame.castID == cID then
				displayStashesResponse();
			end
		end);
	end
end
TRP3_API.inventory.searchForStashesAtPlayerLocation = startStashesRequest;

local function receivedStashesRequest(sender, mapID, posY, posX, castID)
	if sender == Globals.player_id then
		return;
	end
	mapID = tonumber(mapID or 0) or 0;
	posY = tonumber(posY or 0) or 0;
	posX = tonumber(posX or 0) or 0;
	TRP3_API.Log(("%s is asking for stashes in zone %s."):format(sender, mapID));
	for _, stash in pairs(stashesData) do
		if stash.uiMapID == mapID then
			local inRadius = isInRadius(MAX_SEARCH_DISTANCE, posY, posX, stash.posY or 0, stash.posX or 0);
			if inRadius then
				-- P2P response
				local total = CountTable(stash.item);
				Communications.broadcast.sendP2PMessage(sender, SEARCH_STASHES_COMMAND, stash.id, stash.BA.NA, stash.BA.IC, total, castID, stash.CR);
			end
		end
	end
end

local function receivedStashesResponse(sender, id, name, icon, slot, cID, creator)
	TRP3_API.Log(("Received stash %s from %s."):format(name, sender));
	if TRP3_CastingBarFrame.castID == cID then
		tinsert(stashResponse, {sender, id, name, icon, slot, creator});
	else
		TRP3_API.Log(("Wrong cast ID for stashes response."));
	end
end

--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*
-- Toolbar button
--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*

local ACTION_SEARCH_MY = "a";
local ACTION_STASH_CREATE = "c";
local ACTION_STASH_SEARCH = "d";
BINDING_NAME_TRP3_STASHES_LOOKUP = loc.DR_STASHES_SEARCH;

local function onDropButtonAction(actionID)
	if actionID == ACTION_SEARCH_MY then
		searchForItems();
	elseif actionID == ACTION_STASH_CREATE then
		if AddOn_TotalRP3.Map.getPlayerCoordinates() then
			openStashEditor(nil);
		else
			Utils.message.displayMessage(loc.DR_STASHES_ERROR_INSTANCE, Utils.message.type.ALERT_MESSAGE);
		end
	elseif actionID == ACTION_STASH_SEARCH then
		startStashesRequest();
	elseif type(actionID) == "number" then
		showStash(stashesData[actionID], actionID);
	end
end

local function getActionValue(value, x, y)
	if x and y then
		return value;
	end
	return nil;
end

local function onToolbarButtonClick(button)
	local posY, posX = UnitPosition("player");
	local mapID = C_Map.GetBestMapForUnit("player");

	TRP3_MenuUtil.CreateContextMenu(button, function(_, description)
		description:CreateTitle(loc.DR_SYSTEM);
		local myItems = description:CreateButton(loc.DR_SEARCH_BUTTON, function() onDropButtonAction(getActionValue(ACTION_SEARCH_MY, posX, posY)); end);
		TRP3_MenuUtil.SetElementTooltip(myItems, TRP3_API.FormatShortcutWithInstruction("CLICK", loc.DR_SEARCH_BUTTON_TT));

		local searchStashes = description:CreateButton(loc.DR_STASHES_SEARCH, function() onDropButtonAction(getActionValue(ACTION_STASH_SEARCH, posX, posY)); end);
		TRP3_MenuUtil.SetElementTooltip(searchStashes, loc.DR_STASHES_SEARCH_TT .. "|n|n" .. TRP3_API.FormatShortcutWithInstruction("CLICK", loc.DR_STASHES_SEARCH_ACTION));

		local createStashes = description:CreateButton(loc.DR_STASHES_CREATE, function() onDropButtonAction(getActionValue(ACTION_STASH_CREATE, posX, posY)); end);
		TRP3_MenuUtil.SetElementTooltip(createStashes, TRP3_API.FormatShortcutWithInstruction("CLICK", loc.DR_STASHES_CREATE_TT));

		if posX and posY then
			local searchResults = {};
			for stashIndex, stash in pairs(stashesData) do
				if stash.uiMapID == mapID then
					local inRadius = isInRadius(MAX_SEARCH_DISTANCE, posY, posX, stash.posY or 0, stash.posX or 0);
					if inRadius then
						-- Show loot
						tinsert(searchResults, stashIndex);
					end
				end
			end

			if #searchResults > 0 then
				description:CreateDivider();
				description:CreateTitle(loc.DR_STASHES_WITHIN);
				for _, stashIndex in pairs(searchResults) do
					description:CreateButton(getItemLink(stashesData[stashIndex]), onDropButtonAction, stashIndex);
				end
			end
		end
	end);
end

--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*
-- INIT
--*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*-*

local handleMouseWheel = TRP3_API.ui.list.handleMouseWheel;



function dropFrame.init()
	-- Init data
	if not TRP3_Drop then
		TRP3_Drop = {};
	end
	if not TRP3_Drop[Globals.player_realm] then
		TRP3_Drop[Globals.player_realm] = {};
	end
	dropData = TRP3_Drop[Globals.player_realm];
	if not TRP3_Stashes then
		TRP3_Stashes = {};
	end
	if not TRP3_Stashes[Globals.player_realm] then
		TRP3_Stashes[Globals.player_realm] = {};
	end
	stashesData = TRP3_Stashes[Globals.player_realm];

	-- Cleanup
	for index, dropSlot in pairs(dropData) do
		if dropSlot.item.count then
			if dropSlot.item.count == 0 then
				tremove(dropSlot, index);
			end
		else
			dropSlot.item.count = 1;
		end
	end
	for _, stash in pairs(stashesData) do
		for index, stashItem in pairs(stash.item or EMPTY) do
			if stashItem.count then
				if stashItem.count == 0 then
					tremove(stash.item, index);
				end
			else
				stashItem.count = 1;
			end
		end
	end

	-- Migrate (1.0.2)
	for k, _ in pairs(TRP3_Drop) do
		if type(k) == "number" then
			tinsert(dropData, TRP3_Drop[k]);
			TRP3_Drop[k] = nil;
		end
	end
	for k, _ in pairs(TRP3_Stashes) do
		if type(k) == "number" then
			tinsert(stashesData, TRP3_Stashes[k]);
			TRP3_Stashes[k] = nil;
		end
	end

	-- UI
	-- Button on toolbar
	TRP3_API.RegisterCallback(TRP3_Addon, TRP3_Addon.Events.WORKFLOW_ON_LOADED, function()
		if TRP3_API.toolbar then
			local toolbarButton = {
				id = "bb_extended_drop",
				icon = "inv_misc_paperpackage01a",
				configText = loc.DR_SEARCH_BUTTON,
				tooltip = loc.DR_SYSTEM,
				tooltipSub = loc.DR_SYSTEM_TT .. "\n\n" .. TRP3_API.FormatShortcutWithInstruction("CLICK", loc.DR_SYSTEM_ACTION),
				onClick = function(Uibutton, _, button)
					onToolbarButtonClick(Uibutton, button);
				end,
				visible = 1
			};
			TRP3_API.toolbar.toolbarAddButton(toolbarButton);
		end
	end);

	StaticPopupDialogs["TRP3_DROP_ITEM"] = {
		button1 = loc.DR_POPUP_REMOVE,
		button2 = CANCEL,
		button3 = loc.DR_POPUP,
		OnShow = function(self)
			if AddOn_TotalRP3.Map.getPlayerCoordinates() then
				self:GetButton3():Enable();
			else
				self:GetButton3():Disable();
			end
		end,
		OnAccept = function()
			if dropFrame.callbackDestroy then
				dropFrame.callbackDestroy();
			end
		end,
		OnAlt = function()
			if dropFrame.callbackDrop then
				dropFrame.callbackDrop();
			end
		end,
		timeout = false,
		whileDead = true,
		hideOnEscape = true,
		showAlert = true,
	};

	-- Stashes
	TRP3_API.ui.frame.setupMove(stashEditFrame);
	stashEditFrame.cancel:SetText(CANCEL);
	stashEditFrame.cancel:SetScript("OnClick", function() stashEditFrame:Hide() end);
	stashEditFrame.ok:SetText(SAVE);
	stashEditFrame.ok:SetScript("OnClick", function() saveStash() end);

	stashEditFrame.name.title:SetText(loc.DR_STASHES_NAME .. " (" .. loc.DR_STASHES_MAX .. ")");
	setTooltipForSameFrame(stashEditFrame.icon, "RIGHT", 0, 5, loc.UI_ICON_SELECT, TRP3_API.FormatShortcutWithInstruction("LCLICK", loc.UI_ICON_OPENBROWSER) .. "|n" .. TRP3_API.FormatShortcutWithInstruction("RCLICK", loc.UI_ICON_OPTIONS));
	stashEditFrame.icon:RegisterForClicks("LeftButtonUp", "RightButtonUp");
	stashEditFrame.icon:SetScript("OnClick", function(self, button)
		if button == "LeftButton" then
			TRP3_API.popup.showPopup(TRP3_API.popup.ICONS,
				{ parent = stashEditFrame.icon, point = "LEFT", parentPoint = "RIGHT", x = 15 },
				{ iconHandler, nil, nil, stashEditFrame.icon.selectedIcon });
		elseif button == "RightButton" then
			local icon = stashEditFrame.icon.selectedIcon or "TEMP";
			local handler = TRP3_MenuTemplates.CreateIconContextMenuHandler();
			handler:SetPasteCallback(function(copiedIcon) iconHandler(copiedIcon); end);
			TRP3_MenuTemplates.CreateIconContextMenu(self, handler, icon);
		end
	end);
	stashEditFrame.hidden.Text:SetText(loc.DR_STASHES_HIDE);
	setTooltipForSameFrame(stashEditFrame.hidden, "RIGHT", 0, 5, loc.DR_STASHES_HIDE, loc.DR_STASHES_HIDE_TT);

	initStashContainer();
	Communications.broadcast.registerCommand(SEARCH_STASHES_COMMAND, receivedStashesRequest);
	Communications.broadcast.registerP2PCommand(SEARCH_STASHES_COMMAND, receivedStashesResponse);

	TRP3_API.ui.frame.setupMove(stashFoundFrame);
	createRefreshOnFrame(stashFoundFrame, 0.15, function(self)
		local posY, posX = UnitPosition("player");
		if (not posY or not posX) or not isInRadius(MAX_SEARCH_DISTANCE / 2, posY, posX, self.posY, self.posX) then
			self:Hide();
			Utils.message.displayMessage(loc.DR_STASHES_TOO_FAR, 4);
		end
	end);

	-- Stash list
	Communications.registerSubSystemPrefix(STASH_TOTAL_REQUEST, receiveStashRequest);
	Communications.registerSubSystemPrefix(STASH_TOTAL_RESPONSE, receiveStashResponse);
	Communications.registerSubSystemPrefix(STASH_ITEM_REQUEST, onUnstashRequest);
	Communications.registerSubSystemPrefix(STASH_ITEM_RESPONSE, onUnstashResponse);

	stashFoundFrame.widgetTab = {};
	for i=1, 6 do
		local line = stashFoundFrame["slot" .. i];
		tinsert(stashFoundFrame.widgetTab, line);
	end
	stashFoundFrame.decorate = decorateStashSlot;
	handleMouseWheel(stashFoundFrame, stashFoundFrame.slider);
	stashFoundFrame.slider:SetValue(0);
end
