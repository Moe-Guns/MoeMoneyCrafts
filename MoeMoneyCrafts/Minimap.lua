-- Moe Money Crafts — minimap button (LibDBIcon; works with MinimapButtonButton).
local _, ns = ...

ns.On("Init", function()
  local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
  local Icon = LibStub and LibStub("LibDBIcon-1.0", true)
  if not (LDB and Icon) then return end
  local launcher = LDB:NewDataObject("MoeMoneyCrafts", {
    type = "launcher",
    text = "Moe Money Crafts",
    icon = "Interface\\Icons\\INV_Misc_Coin_02",
    OnClick = function(_, button)
      if button == "RightButton" then ns.Print("/mmc to open · /mmc minimap to hide this button") return end
      ns.Fire("Toggle")
    end,
    OnTooltipShow = function(tt)
      tt:AddLine("Moe Money Crafts")
      tt:AddLine("Click to open", 1, 1, 1)
    end,
  })
  Icon:Register("MoeMoneyCrafts", launcher, ns.db.minimap)
  ns.On("MinimapToggle", function()
    if ns.db.minimap.hide then Icon:Hide("MoeMoneyCrafts") else Icon:Show("MoeMoneyCrafts") end
  end)
end)
