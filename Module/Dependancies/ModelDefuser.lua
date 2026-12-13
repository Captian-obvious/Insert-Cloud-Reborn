--!optimize 2

local Debris = game:GetService("Debris");
local knownMaliciousScripts={
    ["Script.....Or is it..."]=true,  -- infamous obfuscator signature
    ["ROFL"]=true, -- old script kiddie favorite
    ["iNfEcTiOn"]=true,-- another old favorite
    ["H4CK3D_BY_1337"]=true, -- yet another old favorite
    ["NukerScript"]=true, -- very common malicious script name
    ["Spread"]=true, -- often included in freemodels to cause lag
    ["Vaccine"]=true, --backdoor
    ["Anti-Lag"]=true, --ironically, this is often used to cause lag
    ["Runtime"]=true, --control bug triggerer
    ["CoreViewSystem"]=true, --*uninserts your apoplexy backdoor*
    ["CoreValidation"]=true, --backdoor
    ["AntiCheat"]=true, --another classic backdoor
    ["LightConfig"]=true, --backdoor final boss
};
local knownMaliciousNames={
    "No samurai plzzz","Anti Lag",
};
local possiblyMaliciousInstances={
    ["JointInstance"]=true,
    ["RotateP"]=true,
    ["BodyPosition"]=true,
    ["BodyGyro"]=true,
    ["BodyVelocity"]=true,
    ["Fire"]=true,
};
local mod={
    modules={},
};

function defuseScript(s)
    if knownMaliciousScripts[s.Name] then
        s.Parent=nil;
        Debris:AddItem(s,0);
        return true;
    end;
    return false;
end;

function defuseInstance(inst)
    local malicious=false;
    if possiblyMaliciousInstances[inst.ClassName] then
        local tocheck=inst:FindFirstChildWhichIsA("BaseScript");
        if (tocheck) then
            tocheck.Parent=nil;
            Debris:AddItem(tocheck,0);
            malicious=true;
        end;
    end;
    for _,maliciousName in pairs(knownMaliciousNames) do
        if string.find(inst.Name:lower(),maliciousName:lower()) then
            inst.Parent=nil;
            Debris:AddItem(inst,0);
            malicious=true;
        end;
    end;
    return malicious;
end;
function mod:defuseInstances(instances)
    if not instances then
        return;
    end;
    for i=1,#instances do
        local item=instances[i];
        if item:IsA("BaseScript") then
            if defuseScript(item) then
                print("Defused malicious script: "..item:GetFullName());
            end;
        else
            if defuseInstance(item) then
                print("Defused malicious instance: "..item:GetFullName());
            end;
        end;
    end;
end;

return mod;
