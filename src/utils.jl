"""
	run_unfold(data_df, bf_vec; 
		remove_time_expanded_Xs=true, 
		extract_data = raw_to_data, 
		verbose::Bool=true, 
		kwargs...)

Run Unfold analysis on all data in data_df. Needs to have PyMNE.jl loaded!

## Arguments
- `data_df::DataFrame`\\
   DataFrame containing BIDS data as returned by `load_bids_data()`. Must contain collumns: :subject, :ses, :task, :run, :raw, :events
- `bf_vec`\\
   Basis function vector as expected by Unfold.jl's `fit()` function.\\
	Can be one of: \\
	- `["eventname" => (formula, basisfunction)]` for overlap corrected models
	- `["eventname" => (formula, timewindow)]` for mass-univariate models, where indicates (start, stop) in seconds with `typeof(timewindow) = Tuple{Real, Real}`

## Keywords

- `remove_time_expanded_Xs::Bool = true`\\
   Removes the timeexpanded designmatrix which significantly reduces the memory-consumption. This Xs is rarely needed, but can be recovered (look into the Unfold.load function)
- `extract_data::function = nothing`\\
   Specify the function to extract the data to a data array. Falls back to `raw_to_data` which uses `get_data` and allows to pick `channels` if no function is povided AND PyMNE is loaded - see @Ref(`raw_to_data`).
- `verbose::Bool = true)`\\
   Show ProgressBar or not.
- `kwargs...`\\
   Will be passed to *both* the `fit()` and  `extract_data()` calls as function inputs.\\
   For possible kwargs to `fit()` please have a look at the Unfold.jl API: https://unfoldtoolbox.github.io/UnfoldDocs/Unfold.jl/stable/references/functions/
"""
function run_unfold(
    data_df::DataFrame,
    bf_vec;
    remove_time_expanded_Xs = true,
    extract_data::Union{Function,Nothing} = nothing,
    verbose::Bool = true,
    sfreq = nothing,
    kwargs...,
)

    # Init results dataframe
    results_df = DataFrame()

    # Check kwargs
    fit_keys = (
        :fit,
        :contrasts,
        :eventcolumn,
        :solver,
        :show_progress,
        :eventfields,
        :show_warnings,
    )
    fit_kwargs = (; (k => v for (k, v) in pairs(kwargs) if k ∈ fit_keys)...)
    extract_data_kwargs = (; (k => v for (k, v) in pairs(kwargs) if k ∉ fit_keys)...)

    # Init progress bar
    pbar = ProgressBar(total = size(data_df, 1))

    for row in eachrow(data_df)

        if verbose
            update(pbar)
            #@printf("Loading subject %s \n",row.subject)
        end

        tmp_events = row.events

        # Assert if first eventfield in events
        # @assert String(eventfields[1]) ∈ names(tmp_events) "Eventfield $(eventfields[1]) not found in events DataFrame. This field is required to define event onsets. Please set the eventfields argument to the collumn that defines your event onsets (in samples)."


        ext_mne = Base.get_extension(@__MODULE__, :MNEext)

        if !isnothing(ext_mne) && extract_data == nothing # Fallback to MNE data extraction if MNE is loaded and no extract_data function is provided
            tmp_data = ext_mne.raw_to_data(row.raw; extract_data_kwargs...)

        elseif extract_data !== nothing # Use user provided data extraction function
            tmp_data = extract_data(row.raw; extract_data_kwargs...)
        else
            error(
                "It seems you have neither loaded PyMNE, nor provided your own data extraction function. If you want to fall back to extract data via raw.get_data simply use ]add PyMNE.jl and using PyMNE to install/ load.",
            )
        end


        # Check for type of model to fit
        tmp = last(bf_vec[1])

        # Fit Overlap Corrected Model if BasisFunction is used
        if tmp[2] isa Unfold.BasisFunction
            m = fit(UnfoldModel, bf_vec, tmp_events, tmp_data; fit_kwargs...)

            # Fit Mass-Univariate Model if time window tuple is used
        elseif tmp[2] isa Tuple{Real,Real}
            @assert size(bf_vec, 1) == 1 && bf_vec[1][1] != Any "Currently only one event type is supported for Mass-Univariate models with UnfoldBIDS. Please change your bf_vec accordingly."

            # Get sfreq from raw
            @assert sfreq !== nothing "It seems you want to run a Mass Univariate model, but you have not provided the sampling frequency (sfreq). Please provide sfreq as a keyword argument to run_unfold."

            # Select the events of interest, honoring the eventcolumn kwarg
            eventcolumn = Symbol(get(fit_kwargs, :eventcolumn, :event))
            @assert String(eventcolumn) ∈ names(tmp_events) "Event column $(eventcolumn) not found in events DataFrame. Please set the eventcolumn keyword accordingly."
            evts = tmp_events[tmp_events[!, eventcolumn] .== bf_vec[1][1], :]

            # Epoch data and drop epochs reaching beyond the data
            data_epochs, times =
                Unfold.epoch(data = tmp_data, tbl = evts, τ = tmp[2], sfreq = sfreq)
            evts, data_epochs = Unfold.drop_missing_epochs(evts, data_epochs)

            # Fit Mass-Univariate Model; events are already subset, so drop eventcolumn
            mu_kwargs = (; (k => v for (k, v) in pairs(fit_kwargs) if k != :eventcolumn)...)
            m = fit(UnfoldModel, tmp[1], evts, data_epochs, times; mu_kwargs...)

        else
            error(
                "Could not determine the model type from bf_vec: expected either a BasisFunction (overlap-corrected) or a (start, stop) time window tuple (mass-univariate), got $(typeof(tmp[2])).",
            )
        end

        if remove_time_expanded_Xs &&
           (m isa UnfoldLinearModel || m isa UnfoldLinearModelContinuousTime)
            #m = typeof(m)(m.design, Unfold.DesignMatrix(designmatrix(m).formulas, missing, designmatrix(m).events), m.modelfit)
            m.designmatrix = [
                typeof(m.designmatrix[k])(
                    Unfold.formulas(m)[k],
                    Unfold.empty_modelmatrix(designmatrix(m)[k]),
                    Unfold.events(m)[k],
                ) for k = 1:length(m.designmatrix)
            ]
        end

        results = DataFrame(
            subject = row.subject,
            ses = row.ses,
            task = row.task,
            run = row.run,
            model = m,
        )

        append!(results_df, results)


    end
    return results_df
end

"""
	unpack_events(df::DataFrame)

Unpack events into tidy data frame; useful with AlgebraOfGraphics.jl

df is expected to be a UnfoldBIDS DataFrame where events are loaded already.
"""
function unpack_events(df::DataFrame)

    return _unpack_column(df, :events)
end

"""
    _unpack_column(df, col)

Internal; concatenate the DataFrames stored in `df[!, col]` into one tidy DataFrame,
tagging each row with its subject/ses/task/run. The stored DataFrames are not modified.
"""
function _unpack_column(df::DataFrame, col::Symbol)
    all_df = DataFrame()
    for row in eachrow(df)
        ismissing(row[col]) && continue
        tmp_df = copy(row[col])
        # `df[!, c] .= x` replaces the column, so pre-existing columns of another type are fine
        tmp_df[!, :subject] .= row.subject
        tmp_df[!, :ses] .= row.ses
        tmp_df[!, :task] .= row.task
        tmp_df[!, :run] .= row.run
        append!(all_df, tmp_df; cols = :union)
    end
    # Change collumn order to look nicer
    select!(all_df, :subject, :ses, :task, :run, Not([:subject, :ses, :task, :run]))
    return all_df
end

"""
	bids_coeftable(model_df)

Turns all models found in model_df into tydy DataFrames and aggregates them in a new DataFrame.
"""
function bids_coeftable(model_df)

    all_results = DataFrame()
    for row in eachrow(model_df)
        tmp_table = coeftable(row.model)
        tmp_df = DataFrame(
            subject = row.subject,
            ses = row.ses,
            task = row.task,
            run = row.run,
            results = tmp_table,
        )
        append!(all_results, tmp_df)
    end

    return all_results
end

"""
	unpack_results(results_df)

Unpack all results into one tidy dataframe/ coeftable.
"""
function unpack_results(results_df)

    return _unpack_column(results_df, :results)
end

"""
	bids_effects(model_df::DataFrame, effects_dict::Dict)

Calculate [mariginalized effect](https://unfoldtoolbox.github.io/UnfoldDocs/Unfold.jl/stable/generated/HowTo/effects/) on all subjects found in the model dataframe using `effects_dict`.
"""
function bids_effects(model_df::DataFrame, effects_dict::Dict)

    all_results = DataFrame()
    for row in eachrow(model_df)
        tmp_df = effects(effects_dict, row.model)

        tmp_df.subject .= row.subject
        tmp_df.ses .= row.ses
        tmp_df.task .= row.task
        tmp_df.run .= row.run
        append!(all_results, tmp_df)
    end

    # Change collumn order to look nicer
    select!(all_results, :subject, :ses, :task, :run, Not([:subject, :ses, :task, :run]))

    return all_results
end

"""
	rename_to_latency(data_df)

This is a convenience function to add a :latency collumn (needed by Unfold) based on another variable in the events_df (e.g. sample)
"""
function rename_to_latency(data_df, symbol::Symbol)
    for row in eachrow(data_df)
        row.events.latency = row.events[!, symbol]
    end
end

"""
	list_all_paths(path)

Internal function to find pathfiles
"""
list_all_paths(path, file_ending, file_pattern; exclude = nothing) = @cont begin
    if isfile(path)
        startswith(basename(path), ".") && return # skip all hidden files
        (any(endswith.(path, file_ending)) && all(occursin.(file_pattern, basename(path)))) &&
            cont(path)
    elseif isdir(path)
        startswith(basename(path), ".") && return # skip all hidden paths
        if exclude !== nothing
            basename(path) in (exclude...,) && return
        end
        for file in readdir(path)
            foreach(
                cont,
                list_all_paths(
                    joinpath(path, file),
                    file_ending,
                    file_pattern,
                    exclude = exclude,
                ),
            )
        end
    end
end

"""
path = erp_core_example()

	Convenience function to load a BIDS conform folder containing three subjects of the P300 task of ERP-Core dataset.
	Returns path to BIDS root folder
"""

function erp_core_example()
    path = artifact"sample_BIDS"
    return path
end

