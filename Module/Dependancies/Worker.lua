--!optimize 2

local module = {};
local task_spawn=task.spawn;
local task_defer=task.defer;
local task_wait=task.wait;
local table_pack=table.pack;
local table_unpack=table.unpack;
local table_remove=table.remove;
export type Worker={
    PendingWorkers:{thread},
    PendingWorkerCount:number,
    MaxWorkers:number,
    ActiveWorkers:number,
};
local function createWorker(workers:Worker,func,...)
    if workers.MaxWorkers==0 then return end;
    if workers.MaxWorkers>0 then -- if maxWorkers is -1, then there is no maximum
        if workers.ActiveWorkers>=workers.MaxWorkers then
            workers.PendingWorkerCount=workers.PendingWorkerCount+1;
            workers.PendingWorkers[workers.PendingWorkerCount]={func,...};
            return "queued";
        end;
    end;
    local args={...};
    task_spawn(function()
        workers.ActiveWorkers=workers.ActiveWorkers+1;
        local success,err=pcall(func,table_unpack(args));
        workers.ActiveWorkers=workers.ActiveWorkers-1;
        if not success then
            warn("Worker error: "..err);
        end;
    end);
    return "started";
end;

function module.createPool(maxWorkers:number): Worker
    return {
        PendingWorkers={},
        PendingWorkerCount=0,
        MaxWorkers=maxWorkers,
        ActiveWorkers=0,
    };
end;
function module.spawnWorker(workers:Worker,func,...)
    return createWorker(workers,func,...);
end;

function module.spawnWorkerDeferred(workers:Worker,func,...)
    return task_defer(createWorker,workers,func,...);
end;

function module.waitForWorkers(workers: Worker, timelimit:number)
    timelimit = timelimit or -1;
    if timelimit == 0 then return end;
    local passed = 0;
    local timedout = false;
    while workers.ActiveWorkers > 0 or workers.PendingWorkerCount > 0 do
        while workers.PendingWorkerCount > 0 and workers.ActiveWorkers < workers.MaxWorkers do
            local job =workers.PendingWorkers[workers.PendingWorkerCount];
            table_remove(workers.PendingWorkers,workers.PendingWorkerCount);
            workers.PendingWorkerCount = workers.PendingWorkerCount - 1;
            createWorker(workers, table_unpack(job));
        end;
        if workers.ActiveWorkers == 0 then break end;
        passed += task_wait();
        if timelimit > 0 and passed >= timelimit then
            timedout = true;
            break;
        end;
    end;
    return timedout;
end;

return module;
