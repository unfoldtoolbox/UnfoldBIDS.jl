"""
    bids_layout(bidsPath::AbstractString;
        derivatives::Bool=true,
        specific_folder::Union{Nothing,AbstractString}=nothing,
        exclude_folder::Union{Nothing,AbstractString}=nothing,
        ses::Union{Nothing,AbstractString}=nothing,
        task::Union{Nothing,AbstractString}=nothing,
        run::Union{Nothing,AbstractString}=nothing)

Main function to load paths of all subjects in one `bids_root` folder. Will return a DataFrame containing all found paths with specific subject information. Used before loading data into memore using [`load_bids_eeg_data`](@ref)

## Keywords
- `derivatives::Bool = true`\\
   Look for data in the derivatives folder
- `specific_folder::Union{Nothing,AbstractString} = nothing`\\
   Specify a specific folder name in either derivatives or bids_root to look for data.
- `exclude_folder::Union{Nothing,AbstractString} = nothing`\\
   Exclude a specific folder from data detection.
- `ses:Union{Nothing,AbstractString} = nothing`\\
   Which session to load; loads all if nothing
- `task::Union{Nothing,AbstractString} = nothing`\\
   Which task to load; loads all if nothing
- `run::Union{Nothing,AbstractString} = nothing`\\
   Which run to load; loads all if nothing
"""
function bids_layout(
    bidsPath::AbstractString;
    derivatives::Bool = true,
    specific_folder::Union{Nothing,AbstractString} = nothing,
    exclude_folder::Union{Nothing,AbstractString} = nothing,
    ses::Union{Nothing,AbstractString} = nothing,
    task::Union{Nothing,AbstractString} = nothing,
    run::Union{Nothing,AbstractString} = nothing,
)

    # Any files with these endings will be returned
    file_ending = [".set", ".fif", ".vhdr", ".edf"]

    file_pattern = [""]
    # Extend file pattern
    if ses !== nothing
        file_pattern = push!(file_pattern, "_ses-" * ses * "_")
    end

    if task !== nothing
        file_pattern = push!(file_pattern, "_task-" * task * "_")
    end

    if run !== nothing
        file_pattern = push!(file_pattern, "_run-" * run * "_")
    end

    # Choose what to ignore and check if derivatives should be used
    exclude = []
    if derivatives
        bidsPath = joinpath(bidsPath, "derivatives")
    else
        push!(exclude, "derivatives")
    end

    if exclude_folder !== nothing
        exclude = push!(exclude, exclude_folder)
    end

    # Choose a specific folder in either ./ or ./derivatives
    if specific_folder !== nothing
        bidsPath = joinpath(bidsPath, specific_folder)
    end



    files_df = DataFrame(subject = [], ses = [], task = [], run = [], file = [])  # Initialize an empty DataFrame to hold results

    all_paths = collect(
        list_all_paths(abspath(bidsPath), file_ending, file_pattern, exclude = exclude),
    )
    #all_paths = collect(find_paths(abspath(bidsPath), exclude));

    if isempty(all_paths)
        throw(
            "No files found at $bidsPath; make sure you have the right path and that your directory is BIDS compatible.",
        )
    end

    # Add additional information
    for path in all_paths
        extract_subject_id!(files_df, path)
    end

    # Check for multiple session/tasks/runs
    check_df(files_df, ses, task, run)

    # add events File names
    try
        add_event_files!(files_df)
    catch
        @warn "Something went wrong with tsv file detection. Needs manual intervention."
    end

    return files_df
end

"""
    extract_subject_id!(files_df, file)

Internal function to get subject information from dataframe.
"""
function extract_subject_id!(files_df, file_path)

    # Make regex for parts
    regex_sub = r"sub-(.+?)_"
    regex_ses = r"ses-(.+?)_"
    regex_task = r"task-(.+?)_"
    regex_run = r"run-(.+?)_"

    # Match and add to DataFrame
    file = basename(file_path)
    sub = match(regex_sub, file)
    ses = match(regex_ses, file)
    task = match(regex_task, file)
    run = match(regex_run, file)
    push!(
        files_df,
        (
            !isnothing(sub) ? sub.captures[1] : missing,
            !isnothing(ses) ? ses.captures[1] : missing,
            !isnothing(task) ? task.captures[1] : missing,
            !isnothing(run) ? run.captures[1] : missing,
            file_path,
        ),
    )
    return files_df
end

"""
    check_df(files_df, ses, task, run)

Internal; Checks if the multiple sessions/task/runs are found if none of these are provided
"""
function check_df(files_df, ses, task, run)
    if ses === nothing && files_df.ses !== missing && length(unique(files_df.ses)) > 1
        @warn "You provided no session, however I found multiple sessions so I loaded all of them! Please check if that was intended."
    end

    if task === nothing && files_df.task !== missing && length(unique(files_df.task)) > 1
        @warn "You provided no task, however I found multiple tasks so I loaded all of them! Please check if that was intended."
    end

    if run === nothing && files_df.run !== missing && length(unique(files_df.run)) > 1
        @warn "You provided no run, however I found multiple runs so I loaded all of them! Please check if that was intended."
    end
end
#-----------------------------------------------------------------------------------------------
# Function loading BIDS data given bidsLayout DataFrame
"""
    load_bids_eeg_data(layout_df; verbose::Bool=true, kwargs...)

Load data found with [`bids_layout`](@ref) into memory.

- `loading_function::Union{Nothing,Function} = nothing` \\
   Function to load EEG data; if nothing provided and PyMNE.jl is loaded, it will use that as default. The function must take a single argument: the file path to the EEG data file.    
- `verbose::Bool = true`\\
   Show ProgressBar
- `kwargs...`\\
   kwargs for CSV.read to load events from .tsv file; e.g. to specify delimeter
"""
function load_bids_eeg_data(
    layout_df;
    loading_function::Union{Nothing,Function} = nothing,
    verbose::Bool = true,
    kwargs...,
)
    # Initialize an empty dataframe
    eeg_df = DataFrame()

    pbar = ProgressBar(total = size(layout_df, 1))


    ext_mne = Base.get_extension(@__MODULE__, :MNEext)
    if isnothing(ext_mne) && isnothing(loading_function)
        error(
            "Either provide your own loading function or make sure to load PyMNE.jl explicitly. Use ]add PyMNE.jl and using PyMNE to install/ load it.",
        )
    elseif !isnothing(ext_mne) && isnothing(loading_function) # Fallback to PyMNE if it's loaded and no function provided
        loading_function = ext_mne._load_with_mne
    end

    # Loop through each EEG data file
    for row in eachrow(layout_df)
        file_path = row.file
        if verbose
            update(pbar)
        end

        # Read EEG data using the provided loading function
        eeg_raw = loading_function(file_path)

        tmp_df = DataFrame(
            subject = row.subject,
            ses = row.ses,
            task = row.task,
            run = row.run,
            raw = eeg_raw,
        )

        append!(eeg_df, tmp_df; promote = true)
    end

    # try to add events
    try
        events = UnfoldBIDS.load_events(layout_df; kwargs...)
        eeg_df[!, :events] = events.events
    catch
        @warn "Something went wrong while adding events to DataFrame. Needs manual intervention."
    end

    # Return the combined EEG data dataframe
    return eeg_df
end

#-----------------------------------------------------------------------------------------------

# Function to load events of all subjects from CSV file into DataFrame
# The function is deprecated but kept for convenience
# NOTE: This is old and should be renamed; kept for now

function collect_events(subjects::Vector{Any}, CSVPath::String; delimiter = nothing)
    AllEvents = DataFrame()
    for sub in subjects
        pathFormated = Printf.Format(CSVPath)

        @assert(length(unique(pathFormated.formats)) == 1)

        events = CSV.read(
            Printf.format(pathFormated, repeat([sub], length(pathFormated.formats))...),
            DataFrame,
            delim = delimiter,
        )
        events.subject .= sub
        append!(AllEvents, events)
    end
    return AllEvents
end

#-----------------------------------------------------------------------------------------------
"""
    add_event_files!(layoutDF)

Function to find and load all events file-paths into Layout-DataFrame.
"""
function add_event_files!(layoutDF)

    allFiles = Union{Missing,String}[]
    # Do some stuff @byrow, i.e. find the tsv files
    for s in eachrow(layoutDF)
        eegFile = basename(s.file)
        # Strip the BIDS suffix (e.g. "_eeg.set", "_ieeg.edf") to get the entity prefix
        suffixIdx = findlast('_', eegFile)
        if isnothing(suffixIdx)
            @error "Could not derive events file name from $eegFile; it has no BIDS suffix."
            push!(allFiles, missing)
            continue
        end
        tmpFile = eegFile[begin:suffixIdx] * "events.tsv"

        if isfile(joinpath(dirname(s.file), tmpFile))
            push!(allFiles, tmpFile)
        else
            @error "No events tsv file found for $eegFile (looked for $tmpFile). Please make sure to provide tsv files for all subjects."
            push!(allFiles, missing)
        end

    end

    layoutDF.events = allFiles

    return layoutDF
end

#-----------------------------------------------------------------------------------------------

# Function to find and load all events files into a DataFrame

"""
    load_events(layoutDF::DataFrame; kwargs...)

Internal function to load events based on paths in the layout Df
"""
function load_events(layoutDF::DataFrame; kwargs...)

    all_events = DataFrame()

    for s in eachrow(layoutDF)
        events =
            ismissing(s.events) ? missing :
            CSV.read(joinpath(dirname(s.file), s.events), DataFrame; kwargs...)
        #events.subject .= s.subject
        append!(
            all_events,
            DataFrame(
                subject = s.subject,
                ses = s.ses,
                task = s.task,
                run = s.run,
                events = events,
            );
            promote = true,
        )
    end

    return all_events
end
