using Unfold, UnfoldBIDS, PyMNE
using LazyArtifacts
using Test
using DataFrames
using Logging

###
@testset "UnfoldBIDS.extract_subject_id!" begin
    # Write your tests here.

    # Tests for extract_subject_id
    files_df = DataFrame(Sub=[], Ses=[], Task=[], Run=[], File=[])
    
    # Test case 1: All fields present
    file1 = "sub-WhatASubject01_ses-02_task-rest_run-01_bold.vhdr"
    files_df = UnfoldBIDS.extract_subject_id!(files_df, file1)
    @test isequal(files_df[1, :], DataFrame(Sub = "WhatASubject01", Ses = "02", Task = "rest", Run = "01", File = file1)[1,:])

    # Test case 2: Missing run
    file2 = "sub-03_ses-04_task-taskname_bold.vhdr"
    files_df = UnfoldBIDS.extract_subject_id!(files_df, file2)
    @test isequal(files_df[2, :], DataFrame(Sub = "03", Ses = "04", Task = "taskname", Run = missing, File = file2)[1,:])

    # Test case 3: Missing session and run
    file3 = "sub-05_task-taskname_bold.vhdr"
    files_df = UnfoldBIDS.extract_subject_id!(files_df, file3)
    @test isequal(files_df[3, :], DataFrame(Sub = "05", Ses = missing, Task = "taskname", Run = missing, File = file3)[1,:])

    # Test case 4: Missing task and run
    file4 = "sub-06_ses-07_bold.vhdr"
    files_df = UnfoldBIDS.extract_subject_id!(files_df, file4)
    @test isequal(files_df[4, :], DataFrame(Sub = "06", Ses = "07", Task = missing, Run = missing, File = file4)[1,:])

    # Test case 5: Only subject
    file5 = "sub-08_bold.vhdr"
    files_df = UnfoldBIDS.extract_subject_id!(files_df, file5)
    @test isequal(files_df[5, :], DataFrame(Sub = "08", Ses = missing, Task = missing, Run = missing, File = file5)[1,:])

    # Test case 6: No matching pattern
    file6 = "no_pattern_here.vhdr"
    files_df = UnfoldBIDS.extract_subject_id!(files_df, file6)
    @test isequal(files_df[6, :], DataFrame(Sub = missing, Ses = missing, Task = missing, Run = missing, File = file6)[1,:])
end

### Find paths

# Create a temporary directory and files for testing
function setup_temp_directory()
    temp_dir = mktempdir()

    # Create some files with different patterns and endings
    open(joinpath(temp_dir, "file1.txt"), "w") do f
        write(f, "Sample text file 1")
    end
    open(joinpath(temp_dir, "file2.log"), "w") do f
        write(f, "Log file content")
    end
    open(joinpath(temp_dir, ".hidden.txt"), "w") do f
       write(f, "Hidden file content")
    end

    # Create a subdirectory
    sub_dir = joinpath(temp_dir, "subdir")
    mkdir(sub_dir)
    open(joinpath(sub_dir, "file3.txt"), "w") do f
        write(f, "Sample text file 3")
    end

    # Create a hidden directory with files
    hidden_dir = joinpath(temp_dir, ".hidden_subdir")
    mkdir(hidden_dir)
    open(joinpath(hidden_dir, "file4.txt"), "w") do f
        write(f, "This file should be ignored")
    end

    return temp_dir
end

@testset "UnfoldBIDS.list_all_paths tests" begin
    # Setup
    temp_dir = setup_temp_directory()

    # Test 1: Simple file ending and pattern match
    result = collect(UnfoldBIDS.list_all_paths(temp_dir, ".txt", "file1"))
	@test length(result) == 1
    @test result[1] == joinpath(temp_dir, "file1.txt")

    # Test 2: Directory traversal with file ending ".txt"
    result = collect(UnfoldBIDS.list_all_paths(temp_dir, ".txt", ""))
	@test length(result) == 2 # file1.txt and subdir/file3.txt
    @test joinpath(temp_dir, "file1.txt") in result
    @test joinpath(temp_dir, "subdir", "file3.txt") in result

    # Test 3: Hidden files/directories should be ignored
    result = collect(UnfoldBIDS.list_all_paths(temp_dir, ".txt", ""; exclude=nothing))
	@test length(result) == 2 # should not include hidden files

    # Test 4: Exclude certain directories
    result = collect(UnfoldBIDS.list_all_paths(temp_dir, ".txt", ""; exclude=["subdir"]))
	@test length(result) == 1 # Only file1.txt should be listed, subdir excluded
    @test joinpath(temp_dir, "file1.txt") in result

    # Test 5: No matches
    result = collect(UnfoldBIDS.list_all_paths(temp_dir, ".md", ""))
	 @test length(result) == 0 # No markdown files present
end

### UnfoldBIDS.check_df

# Test cases
@testset "UnfoldBIDS.check_df tests" begin
    # Test 1: Multiple sessions, should trigger a warning
    files_df = DataFrame(ses = ["ses1", "ses2"], task = ["task1", "task1"], run = ["run1", "run1"])
    @test_logs (:warn,) begin
    	  UnfoldBIDS.check_df(files_df, nothing, "task1", "run1")
    end
    
    # Test 2: No session provided but only one unique session, should not trigger a warning
    files_df = DataFrame(ses = ["ses1"], task = ["task1"], run = ["run1"])
    @test_logs begin
        UnfoldBIDS.check_df(files_df, nothing, "task1", "run1")
    end

    # Test 3: Multiple tasks, should trigger a warning
    files_df = DataFrame(ses = ["ses1", "ses1"], task = ["task1", "task2"], run = ["run1", "run1"])
    @test_logs (:warn,) begin
        UnfoldBIDS.check_df(files_df, "ses1", nothing, "run1")
    end

    # Test 4: Multiple runs, should trigger a warning
    files_df = DataFrame(ses = ["ses1", "ses1"], task = ["task1", "task1"], run = ["run1", "run2"])
    @test_logs (:warn,) begin
        UnfoldBIDS.check_df(files_df, "ses1", "task1", nothing)
    end

    # Test 5: No warning when ses, task, and run are provided and have single unique values
    files_df = DataFrame(ses = ["ses1", "ses1"], task = ["task1", "task1"], run = ["run1", "run1"])
    @test_logs begin
        UnfoldBIDS.check_df(files_df, "ses1", "task1", "run1")
    end
    
    # Test 6: Handling missing values in ses, task, and run fields (no warnings)
    files_df = DataFrame(ses = [missing, missing], task = [missing, missing], run = [missing, missing])
    @test_logs begin
        UnfoldBIDS.check_df(files_df, nothing, nothing, nothing)
    end
end


## Test run_unfold
# This only tests if unold runs without error/ warning
@testset "UnfoldBIDS.run_unfold tests" begin
    data_path = artifact"sample_BIDS"
    layout = bids_layout(data_path, derivatives=false)

    data_df = load_bids_eeg_data(layout)

    basisfunction = firbasis(τ=(-0.2,.8),sfreq=1024)
    f  = @formula 0~1
    bfDict = ["stimulus"=>(f,basisfunction)]
    UnfoldBIDS.rename_to_latency(data_df, :sample) # add :latency collumn in events;
    
    @test_logs begin
        run_unfold(data_df, bfDict; verbose = false, eventcolumn="trial_type");
    end
end
## Test save_results / load_results
@testset "UnfoldBIDS.save_results and load_results tests" begin
    layout = bids_layout(artifact"sample_BIDS", derivatives=false)
    data_df = load_bids_eeg_data(layout)
    UnfoldBIDS.rename_to_latency(data_df, :sample)
    bfDict = ["stimulus" => (@formula(0 ~ 1), firbasis(τ=(-0.2, 0.8), sfreq=1024))]
    results = run_unfold(data_df, bfDict; verbose=false, eventcolumn="trial_type")
    n = nrow(results)

    bids_root = mktempdir() # no derivatives folder yet; save_results has to create it
    save_dir = joinpath(bids_root, "derivatives", "Unfold")
    saved_files() = sort([f for (_, _, fs) in walkdir(save_dir) for f in fs])
    expected = sort(["sub-$(s)_task-$(t)_unfold.jld2" for (s, t) in zip(results.subject, results.task)])

    # Test 1: First save creates one BIDS-named file per subject
    save_results(results, bids_root)
    @test saved_files() == expected
    @test all(isfile(joinpath(save_dir, "sub-$s", "eeg", "sub-$(s)_task-$(t)_unfold.jld2"))
              for (s, t) in zip(results.subject, results.task))

    # Test 2: overwrite=false skips existing files with a warning instead of erroring
    saved_paths() = sort([joinpath(r, f) for (r, _, fs) in walkdir(save_dir) for f in fs])
    mtimes = mtime.(saved_paths())
    @test_logs(fill((:warn, r"skipping subject"), n)..., save_results(results, bids_root))
    @test saved_files() == expected
    @test mtime.(saved_paths()) == mtimes

    # Test 3: overwrite=true silently overwrites existing files
    @test_logs save_results(results, bids_root; overwrite=true)
    @test saved_files() == expected

    # Test 4: load_results returns the saved models with identical coefficients
    loaded = load_results(bids_root)
    @test nrow(loaded) == n
    @test sort(loaded.subject) == sort(results.subject)
    for row in eachrow(results)
        lrow = only(eachrow(loaded[loaded.subject .== row.subject, :]))
        @test lrow.task == row.task
        @test coef(lrow.model) ≈ coef(row.model)
    end

    # Test 5: lazy loading only returns file paths
    lazy = load_results(bids_root; lazy=true)
    @test nrow(lazy) == n
    @test all(isfile, lazy.file)
    @test !hasproperty(lazy, :model)

    # Test 6: filtering by task; non-existing task throws
    @test nrow(load_results(bids_root; task=results.task[1], lazy=true)) == n
    @test_throws Any load_results(bids_root; task="doesnotexist")

    # Test 7: overwrite as a string keeps existing files and saves with a prefix
    @test_logs save_results(results, bids_root; overwrite="v2_")
    @test saved_files() == sort(vcat(expected, "v2_" .* expected))

    # Test 8: loading from a non-existing derivatives subfolder throws
    @test_throws Any load_results(bids_root; derivatives_subfolder="nothing_here")
    # Test 9: saving into a non-existing bids_root throws
    @test_throws Any save_results(results, joinpath(bids_root, "missing_root"))
end

### Regression tests on a small synthetic BIDS tree

# Layout:
#   sub-1/eeg:  task-a run-1 (with events), task-a run-10 (no events.tsv)
#   sub-2/ieeg: task-a run-1 (iEEG suffix, with events with a different column)
function setup_fake_bids()
    root = mktempdir()
    d1 = mkpath(joinpath(root, "sub-1", "eeg"))
    touch(joinpath(d1, "sub-1_task-a_run-1_eeg.set"))
    touch(joinpath(d1, "sub-1_task-a_run-10_eeg.set"))
    write(joinpath(d1, "sub-1_task-a_run-1_events.tsv"), "onset\tx\n1.0\t1\n3.0\t2\n")
    d2 = mkpath(joinpath(root, "sub-2", "ieeg"))
    touch(joinpath(d2, "sub-2_task-a_run-1_ieeg.edf"))
    write(joinpath(d2, "sub-2_task-a_run-1_events.tsv"), "onset\ty\n2.0\t5\n")
    return root
end

@testset "bids_layout entity filters match exactly" begin
    root = setup_fake_bids()
    # run="1" must not also pick up run-10
    layout = bids_layout(root; derivatives = false, run = "1")
    @test sort(layout.run) == ["1", "1"]
    # task="a" must not match through other entities/paths
    @test_throws Any bids_layout(root; derivatives = false, task = "b")
end

@testset "events file detection per recording" begin
    root = setup_fake_bids()
    layout = @test_logs (:warn,) (:error, r"No events tsv file found") match_mode = :any bids_layout(
        root;
        derivatives = false,
    )
    @test :events in propertynames(layout)
    ev = Dict(basename.(layout.file) .=> layout.events)
    # a missing events file only affects its own row
    @test ismissing(ev["sub-1_task-a_run-10_eeg.set"])
    @test ev["sub-1_task-a_run-1_eeg.set"] == "sub-1_task-a_run-1_events.tsv"
    # iEEG suffix is stripped correctly
    @test ev["sub-2_task-a_run-1_ieeg.edf"] == "sub-2_task-a_run-1_events.tsv"
end

@testset "unpack_events does not mutate and unions columns" begin
    root = setup_fake_bids()
    layout = with_logger(NullLogger()) do
        bids_layout(root; derivatives = false)
    end
    # NamedTuple stands in for a raw object (a Matrix would be split into columns)
    data_df = load_bids_eeg_data(layout; loading_function = f -> (data = rand(2, 10),), verbose = false)
    @test :events in propertynames(data_df)
    @test count(ismissing, data_df.events) == 1

    names_before = [names(e) for e in skipmissing(data_df.events)]
    tidy = unpack_events(data_df)
    @test [names(e) for e in skipmissing(data_df.events)] == names_before
    @test nrow(tidy) == 3
    @test issubset(["subject", "ses", "task", "run", "onset", "x", "y"], names(tidy))
end

@testset "save_results creates missing derivatives folder" begin
    root = mktempdir() # no derivatives/ folder
    m = fit(
        UnfoldModel,
        [Any => (@formula(0 ~ 1), range(0, 0.2, length = 3))],
        DataFrame(a = rand(5)),
        rand(1, 3, 5),
    )
    results = DataFrame(subject = ["1"], ses = [missing], task = ["a"], run = ["1"], model = [m])
    save_results(results, root)
    @test isfile(joinpath(root, "derivatives", "Unfold", "sub-1", "eeg", "sub-1_task-a_run-1_unfold.jld2"))
end

@testset "run_unfold mass-univariate" begin
    sfreq = 100
    evts = DataFrame(
        trial_type = repeat(["stim", "resp"], 20),
        latency = 50:50:2000,
        cond = rand(40),
    )
    data_df = DataFrame(
        subject = ["1"],
        ses = [missing],
        task = ["a"],
        run = ["1"],
        raw = [nothing],
        events = [evts],
    )
    res = run_unfold(
        data_df,
        ["stim" => (@formula(0 ~ 1 + cond), (-0.1, 0.3))];
        extract_data = (raw; kw...) -> rand(3, 2100),
        sfreq = sfreq,
        eventcolumn = "trial_type",
        verbose = false,
    )
    @test res.model[1] isa UnfoldLinearModel
    @test size(coef(res.model[1]), 1) == 3 # channels
    @test nrow(Unfold.events(res.model[1])[1]) == 20 # only "stim" events

    # unknown model specification gives a clear error
    @test_throws ErrorException run_unfold(
        data_df,
        ["stim" => (@formula(0 ~ 1), :notabasis)];
        extract_data = (raw; kw...) -> rand(3, 2100),
        verbose = false,
    )
end

using UnicodePlots, Term
@testset "inspect_events" begin
    root = setup_fake_bids()
    layout = with_logger(NullLogger()) do
        bids_layout(root; derivatives = false)
    end
    data_df = load_bids_eeg_data(layout; loading_function = f -> (data = rand(2, 10),), verbose = false)
    redirect_stdout(devnull) do
        @test_nowarn inspect_events(data_df, :onset)
        @test_nowarn inspect_events(data_df, :onset; subject = "1")
        @test_nowarn inspect_events(data_df, :onset; subject = 1) # Int subject
    end
    @test_throws AssertionError inspect_events(data_df, :doesnotexist)
end
