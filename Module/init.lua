local Configuration={
    Caching=true,
    Sandboxed=true,
    DisableScripts=true,
    UnlockParts=true,
    DefaultSettings={ -- arkos ratings on the configs from 0 to 10
        AnchorParts=false, -- 1/10, 
        --most parts aireadly have what needs to be anchored or not on enabling this might break models
        PreciseMeshParts=true, -- 6/10
        --i mean people who want realistic geomerty might want it to be realistic
        FECompatible=false, -- 5/10
        -- dosent even work
        RemoveDecals=false, -- 1/10
        --few use cases and i dont know why'd i waant it
        RemoveScripts=false, -- 4/10
        --most stuff has scripts but i guess if you only want the build it works
        GridSize=0.0, --no snap by default
        RotationSnap=45.0, -- 45 degrees default
    },
    DefaultParent=workspace,
    DefaultBuildParent=workspace,
    DebugMode=false,
    RetryOnRateLimit=true,
    MaxChildrenPerFrame=100, --limit how many coroutines can spawn for Unions/MeshParts
};
local HttpService=game:GetService("HttpService");
local ReplicatedStorage=game:GetService("ReplicatedStorage");
local modelAssembler=require(script.Dependancies.ModelAssembler);
local modelDefuser=require(script.Dependancies.ModelDefuser);
local string_format=string.format;
local buildAsset=modelAssembler.buildAsset;
local serverplaceid=game.PlaceId; --server place id
local insertCloudCache={};
local SolidModelingInitialized=false;
local SolidModelingUrl=nil;
local queue={};
local queueSize=500;
local MessageTypes={
    ["info"]=print,
    ["warn"]=warn,
    ["error"]=function(prefix,...)
        warn(prefix,"ERR:",...);
    end,
};

export type QueueEntry={
    Sending:boolean,
    Send:()->(),
    AssetId:number,
    Fire:BindableEvent,
}
export type LoggerMessage={
    MessageType: string,
    MessageText: string,
    Arguments: any,
};

--[[
Logs various messages about the state of the module, and of <code>LoggerMessage.MessageType</code>
]]
local function logMsg(msg:LoggerMessage,...): () -> ()
    local prefix="[ Insert Cloud ]";
    if typeof(msg)=="string" then
        msg={
            MessageType="info",
            MessageText=msg,
        };
    end;
    local msgType=msg.MessageType;
    if MessageTypes[msgType] then
        MessageTypes[msgType](prefix,msg.MessageText,...);
    else
        print(prefix,msg.MessageText); --indentical to info
    end;
end;
local function print_if_debug(...)
    if Configuration.DebugMode then
        print(...);
    end;
end;
local function getDefaultSettings()
    return Configuration.DefaultSettings;
end;
local function antideath(instance:Instance,expectedParent:Instance)
    if not instance then
        return;
    end;
    task.spawn(function()
        local current=instance:Clone();
        while current~=nil and current~=expectedParent do
            current.Parent=expectedParent;
            local ch,par=current.AncestryChanged:Wait();
            if par~=expectedParent then
                if current then current:Destroy() end;
                current=instance:Clone();
            end;
        end;
    end);
end;
local function initCenter(mdl:Model)
    local centercf,modelsize=mdl:GetBoundingBox();
    local cent_part=Instance.new("Part");
    cent_part.Name="CenterPart";
    cent_part.Anchored=true;
    cent_part.CanCollide=false;
    cent_part.Transparency=1;
    cent_part.Size=Vector3.new(0,0,0);
    cent_part.CFrame=CFrame.new(centercf.Position)*CFrame.new(0,-modelsize.Y/2,0);
    cent_part.Parent=mdl;
    mdl.PrimaryPart=cent_part;
end;
function requestORQueue(url:string|Secret,assetIdString:string,ver:number,apiKey:Secret,assetType:string)
    local full_url;
    if typeof(url)=="Secret" then
        local appended="/"..assetIdString.."?placeId="..serverplaceid;
        if ver then
            appended=appended.."&version="..ver;
        end;
        if assetType then
            appended=appended.."&type="..assetType;
        end;
        full_url=url:AddSuffix(appended);
    else
        full_url=url.."/"..assetIdString.."?placeId="..serverplaceid;
        if ver then
            full_url=full_url.."&version="..ver;
        end;
        if assetType then
            full_url=full_url.."&type="..assetType;
        end;
    end;
    local suc,res,errInf;
    while not errInf or #queue>0 do
        suc,res=pcall(function()
            local response=HttpService:RequestAsync({
                Url=full_url,
                Method="GET",
                Headers={
                    ["Accept"]="application/json",
                    ["x-api-key"]=apiKey,
                },
            });
            if not response.Success then
                local statusCode=response.StatusCode;
                local statusMessage=response.StatusMessage;
                if (statusCode==429 and #queue<=queueSize) and Configuration.RetryOnRateLimit then
                    logMsg({
                        MessageType="warn",
                        MessageText="HTTP 429 (Too Many Requests) for asset " .. assetIdString .. " (Place ID: " .. serverplaceid .. ")."
                    });
                    local queueEntry:QueueEntry={
                        IsRetry=true,
                        Sending=false, --once this goes true, it will request the asset and remove it from queue
                        Fire=Instance.new("BindableEvent");
                        AssetId=tonumber(assetIdString),
                    };
                    queue[#queue+1]=queueEntry;
                    queueEntry.Fire.Event:Wait();
                    print("Retrying asset " .. assetIdString .. " (Place ID: " .. serverplaceid .. ") in queue.");
                    return;
                end;
                errInf={
                    StatusCode=statusCode,
                    StatusMessage=statusMessage
                };
                logMsg({
                    MessageType="error",
                    MessageText="Failed to load asset "..assetIdString.." due to request error: "..statusMessage.." ("..statusCode..")",
                });
                return nil;
            end;
            return HttpService:JSONDecode(response.Body);
        end);
        if ((not suc) or res) then
            break;
        end;
    end;
    --if (not suc and tostring(res)=="Number of requests exceeded limit") and Configuration.RetryOnRateLimit then
    --    return handleQueue(url,assetId,serverplaceid,ver,api_key,assetType);
    --end;
    return suc,res,errInf;
end;
local function fetchAndDecode(assetIdString,ver,apiKey,url,loadSettings,parent)
    local suc,res,errInf=requestORQueue(url,assetIdString,ver,apiKey);
    if not suc then
        errInf=tostring(res);
        logMsg({
            MessageType="error",
            MessageText="Failed to load asset "..assetIdString..": "..errInf;
        });
        return nil,errInf;
    end;
    if res~=nil then
        local loaded=buildAsset(res,assetIdString,parent,loadSettings or getDefaultSettings());
        logMsg({
            MessageType="info",
            MessageText="Loaded asset "..assetIdString.." successfully!";
        });
        initCenter(loaded);
        return loaded;
    end;
    return nil,errInf;
end;
local function prepareAsset(model:Model,loadSettings)
    local anchorParts = loadSettings.AnchorParts;
    local removeDecals = loadSettings.RemoveDecals;
    local removeScripts = loadSettings.RemoveScripts;
    local desc=model:GetDescendants();
    for i=1,#desc do
        local v=desc[i];
        if anchorParts and (v:IsA("BasePart")) then
            v.Anchored=true;
        elseif removeDecals and (v:IsA("Decal") or v:IsA("Texture")) then
            v:Destroy();
        elseif removeScripts and (v:IsA("BaseScript") or v:IsA("ModuleScript")) then
            v:Destroy();
        end;
    end;
end;
local mod={
    isInitialized=false,
    _VERSION="9.2.0", --module version
    _DEVELOPERS={
        ["Superduperdev2 (@Superduperbloxer2)"]="Lead Developer (RBXM Parser, LXM modifications, Insert Cloud Module)", -- aka Captian-obvious (Lead Developer)
        ["Fallen (@josejr0322)"]="Loadstring module", -- loadstring provided
        ["vxnquish (@TNA_Cup)"]="Collaborator (helped with a few things on the server side)", -- Collaborator
        ["god (@servertechnology)"]="the idea man", -- idea man
        ["metatablecat"]="LXM original code"
    }
};
print("Insert Cloud v"..mod._VERSION.." by Superduperdev2 (@Superduperbloxer2) loaded successfully!");
--[[ Initializes the module ]]
function initialize()
    if mod.isInitialized then return end;
    mod.isInitialized=true;
    modelAssembler.initialize(Configuration,mod);
    local loadstringModule=script:FindFirstChild("Loadstring");
    if loadstringModule then
        loadstringModule.MODULE.Value=script;
        antideath(loadstringModule,ReplicatedStorage);
    end;
end;
--[[
Initializes the SolidModeling part of the module
]]
function initializeSolidModeling(fetchUrl:string|Secret)
    if SolidModelingInitialized then return end;
    SolidModelingInitialized=true;
    SolidModelingUrl=fetchUrl;
end;

initialize();
function mod:SetSolidModelingFetchUrl(url:string|Secret)
    SolidModelingUrl=url;
    if not SolidModelingInitialized then
        initializeSolidModeling(url);
    end;
end;

--[[
Loads model by ID <code>assetid</code> from <code>url</code> and returns a container model for it
]]
function mod:LoadAssetAsync(url:Secret|string,apiKey:Secret,assetId:number,loadSettings,parent:Instance?,ver:number):Model
    assert((typeof(url)=="string" or typeof(url)=="Secret"),"URL Parameter is invalid, must be a valid string");
    assert((apiKey and typeof(apiKey)=="Secret") or (apiKey==nil),"APIKey Parameter is invalid, must be a Secret");
    assert((typeof(assetId)=="number" and assetId==assetId and assetId%1==0 and assetId>=0),"AssetId Parameter is invalid, must be a whole number");
    assert((loadSettings and type(loadSettings)=="table") or (loadSettings==nil),"Settings Parameter is invalid, must be a valid table or nil");
    assert((parent and parent:IsA("Instance")) or (parent==nil),"Parent Parameter is invalid, must be a valid instance or nil");
    if not SolidModelingInitialized then initializeSolidModeling(url) end;
    local assetIdString=tostring(assetId);
    logMsg({
        MessageType="info",
        MessageText="Loading asset "..assetIdString;
    });
    local cachingEnabled=Configuration.Caching;
    if cachingEnabled then
        local cache=insertCloudCache[assetIdString];
        if cache then
            local model=cache:Clone();
            model.Parent=parent;
            logMsg({
                MessageType="info",
                MessageText="Loaded asset "..assetIdString.." from cache successfully!"
            });
            prepareAsset(model,loadSettings or getDefaultSettings());
            return model;
        end;
    end;
    local model,errinf=fetchAndDecode(assetIdString,ver,apiKey,url,loadSettings,parent);
    if model then
        if cachingEnabled then
            insertCloudCache[assetIdString]=model:Clone();
        end;
        prepareAsset(model,loadSettings or getDefaultSettings());
    end;
    return model,errinf;
end;
--[[ 
Loads a SolidModel asset and returns its ChildData property (used internally to make UnionOperations work)
]]
function mod.fetchExternalChildData(assetId:number)
    assert((typeof(assetId)=="number" and assetId==assetId and assetId%1==0 and assetId>=0),"AssetId Parameter is invalid, must be a whole number");
    local assetIdString=tostring(assetId);
    local suc,res,err=requestORQueue(SolidModelingUrl,assetIdString,nil,nil,"SolidModel");
    if not suc then
        logMsg({
            MessageType="error",
            MessageText="Failed to load asset "..assetIdString..": "..res;
        });
    end;
    if not res then return end;
    if not res.tree then return end;
    local instance=res.tree[1];
    if not instance then return end;
    return instance.properties.ChildData.value;
end;
--[[ 
Gets default settings for loading assets 
]]
function mod:GetDefaultSettings()
    return getDefaultSettings();
end;

--[[ Clears the cache ]]
function mod:ClearCache()
    table.clear(insertCloudCache);
end;
function mod:RemoveFromCache(assetId:number)
    insertCloudCache[tostring(assetId)]=nil;
end;
--[[ 
Fixes model for completion of inserted object(s)
]]
function mod:CompileAsset(model:Model,parent:Instance?)
    assert((model and typeof(model)=="Instance"),"The model parameter must be a valid Model instance");
    assert((parent and typeof(parent)=="Instance") or (parent==nil),"Parent parameter must be a valid instance or nil");
    pcall(function() model.PrimaryPart:Destroy() end);
    parent=parent or Configuration.DefaultParent;
    local desc=model:GetDescendants();
    modelDefuser:defuseInstances(desc);
    for i=1,#desc do
        local v=desc[i];
        if (v:IsA("Script") or v:IsA("LocalScript")) and (v:GetAttribute("IsDisabled")==false) then
            v.Disabled=false;
        elseif v:IsA("Sound") then
            v.Playing=v:GetAttribute("IC_Playing");
        end;
    end;
    local roots=model:GetChildren();
    model.Parent=parent;
    model:MakeJoints();
    for i=1,#roots do
        roots[i].Parent=parent;
    end;
    model:Destroy();
    return unpack(roots);
end;
--[[ 
Loads code based on a type, code, and the player
]]
function mod:LoadCode(code:string,typ:string,plr:Player,parent:Instance,enabled:boolean)
    local s = modelAssembler.newScript((typ~="server") and true or false)
    s:SetAttribute("Source",tostring(code))
    if s:FindFirstChild("Player") then
        s.Player.Value=plr;
    end;
    s.Enabled = enabled;
    s.Parent = parent;
    return s;
end;

--[[ 
Restarts the server (requires *YOUR* API key) 
]]
function mod:RestartServer(url:string|Secret,apiKey:Secret,reason:string):boolean?
    assert((typeof(url)=="string" or typeof(url)=="Secret"),"URL Parameter is invalid, must be a valid string");
    assert((apiKey and typeof(apiKey)=="Secret"),"APIKey Parameter is invalid, must be a Secret");
    assert((reason and typeof(reason)=="string") or (reason==nil),"Reason must be a string");
    local full_url;
    if typeof(url)=="Secret" then
        full_url=url:AddSuffix("/restart");
    else
        full_url=url.."/restart";
    end;
    local suc,res=pcall(function()
        local response=HttpService:RequestAsync({
            Url=full_url,
            Method="POST",
            Headers={
                ["Content-Type"]="application/json",
                ["x-api-key"]=apiKey,
            },
            Body=HttpService:JSONEncode({
                placeId=serverplaceid,
                jobId=game.JobId,
                reason=reason or "No reason provided",
            }),
        });
        local succeeded=response.Success;
        if not succeeded then
            logMsg({
                MessageType="error",
                MessageText="Failed to restart server due to request error: "..response.StatusMessage.." ("..tostring(response.StatusCode)..")"
            });
        end;
        return succeeded;
    end);
    if not suc then
        logMsg({
            MessageType="error",MessageText="Failed to restart server: "..tostring(res)
        });
        return false;
    end;
    return res;
end;
--[[
Deprecated, Module initializes itself now
]]
@deprecated
function mod:initialize()
    return initialize();
end;
--[[
Deprecated, SolidModeling initializes itself now and lets you set the fetchUrl with SetSolidModelingFetchUrl()
]]
@deprecated
function mod:initializeSolidModeling(fetchUrl:string)
    return initializeSolidModeling(fetchUrl);
end;
--[[
Deprecated varient of InsertCloud:LoadAssetAsync()
]]
@deprecated
function mod:LoadAsset(url:string,assetid:number,loadSettings,parent:Instance?,position:Vector3,ver:number):Model
    --logMsg("warn","The LoadAsset method is deprecated, please use LoadAssetAsync instead");
    return self:LoadAssetAsync(url,assetid,loadSettings,parent,position,ver);
end;
--[[ 
Deprecated Varient of InsertCloud:CompileAsset()
]]
@deprecated
function mod:compile_asset(model:Model,parent:Instance?)
    return self:CompileAsset(model,parent)
end
--[[
Deprecated Varient of InsertCloud:RestartServer()
]]
@deprecated
function mod:restart_server(url:string,apikey:string,reason:string)
    return self:RestartServer(url,apikey,reason)
end
--[[ 
Deprecated varient of InsertCloud:LoadSolidModel()
]]
@deprecated
function mod:loadSolidModel(assetid:number)
    return self:LoadSolidModel(assetid)
end
--[[ 
Deprecated varient of InsertCloud:GetDefaultSettings()
]]
@deprecated
function mod:getDefaultSettings()
    return getDefaultSettings();
end;
--[[
Prints the developers of the module to console.
]]
function mod:credits()
    print("Insert Cloud v"..self._VERSION.." by:");
    for name,v in pairs(self._DEVELOPERS) do
        print("-",name, ":", v);
    end;
end;
--[[
Returns the module version
]]
function mod:getVersion()
    return self._VERSION;
end;

task.spawn(function()
    while task.wait(2) do
        if #queue>0 then
            local job:QueueEntry=queue[1];
            if job then
                task.spawn(function()
                    job.Fire:Fire();
                    task.delay(.1,function()
                        job.Fire:Destroy();
                    end);
                end);
            end;
            table.remove(queue,1);
        end;
    end;
end);

return mod;
