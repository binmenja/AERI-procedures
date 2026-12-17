function [] = processDailyAERIdata_GEOMS(root_dir, mat, nc, debugTemp, doBiasVars, withCh2)
% Function to process all AERI data in the specified directory
% Inputs:
% root_dir - root directory containing AERI data files
% mat - boolean flag to save data in .mat format, default off
% nc - boolean flag to save data in netCDF (GEOMS) format
% debugTemp - boolean flag to include additional temperature variables
% doBiasVars - boolean flag to include bias variables
% withCh2 - boolean flag to add channel 2 (1800-3020 cm-1, from the C2 file) after channel 1
%           on the same WAVENUMBER axis, default off (channel 1 only, 520-1800 cm-1)
%
% Outputs:
% all_rad - cleaned radiometric data
% all_dates - corresponding timestamps
% overall_flag_counts - total count of flags across all files
% overall_flag_percentages - percentage of flags across all files

close all; 

if nargin < 4 || isempty(debugTemp), debugTemp = false; end 
if nargin < 5 || isempty(doBiasVars), doBiasVars = false; end 
if nargin < 6 || isempty(withCh2), withCh2 = false; end

if doBiasVars
    debugTemp = true; 
end

% Constants
MOPD = 1.03702765; % cm

% Get all AERI data files in the directory and subdirectories
aeri_files = dir(fullfile(root_dir, '**', '*C1_rnc.nc'));
qc_files = dir(fullfile(root_dir, '**', '*QC.nc'));
sum_files = dir(fullfile(root_dir, '**', '*sum.nc'));
f1_files = dir(fullfile(root_dir, '**', '*F1_cxs.nc'));

% Filter out hidden/system files (starting with .) like ._ files on macOS external drives
if ~isempty(aeri_files), aeri_files = aeri_files(~startsWith({aeri_files.name}, '.')); end
if ~isempty(qc_files), qc_files = qc_files(~startsWith({qc_files.name}, '.')); end
if ~isempty(sum_files), sum_files = sum_files(~startsWith({sum_files.name}, '.')); end
if ~isempty(f1_files), f1_files = f1_files(~startsWith({f1_files.name}, '.')); end

% Define the specific flag names to track
flag_names = {
    'abb_temp_outlier_flag', 'abb_thermistor_flag', 'air_interferometer_outlier_flag',...
    'bst_temp_outlier_flag', 'cross_correlation_check', 'detector_check', ...
    'detector_temp_check', 'hatch_flag', 'hbb_covariance_flag', ...
    'hbb_lw_nen_check', 'hbb_stable_flag', 'hbb_std_dev_flag', ...
    'hbb_sw_nen_check', 'hbb_temp_outlier_flag', 'hbb_thermistor_flag', ...
    'hysteresis_check', 'imaginary_radiance_flag', 'lw_responsivity_flag', ...
    'missing_data_flag', 'safing_flag', 'sce_temp_deviation_check', ...
    'sky_brightness_temp_spectral_averages_ch1_flag', 'sky_brightness_temp_spectral_averages_ch2_flag', ...
    'spike_check', 'sw_responsivity_flag'
    };

% Bit values for the FLAG.MEASUREMENT.QUALITY bitmask (CF flag_masks convention): 1, 2, 4, ... 2^24
flag_masks = int32(2.^(0:length(flag_names)-1));

% Initialize overall flag statistics
overall_flag_counts = struct();
overall_flag_percentages = struct();
total_observations = 0;

% Process each AERI file
for i = 1:length(aeri_files)
    try
        aeri_file = fullfile(aeri_files(i).folder, aeri_files(i).name);
        
        % Read latitude, longitude, and altitude from the file
        try
            lat = ncread(aeri_file, 'Latitude');
            lat = lat(1);
            lon = ncread(aeri_file, 'Longitude');
            lon = lon(1);
            altitude = ncread(aeri_file, 'Altitude');
            altitude = altitude(1);
        catch
            if contains(lower(aeri_file), 'ponex')
                % some reprocessed PONEX RNC files have no position fields; the site position is used below anyway
                lat = NaN; lon = NaN; altitude = NaN;
            else
                warning('Could not read location data from file: %s. Skipping.', aeri_file);
                continue;
            end
        end
        
        % Determine location and serial number based on latitude/longitude
        % Define known site locations with tolerance
        tolerance = 0.2; % degrees 
        
        % Known site coordinates
        gault_lat = 45.54;
        gault_lon = -73.15;
        nrc_lat = 45.45;
        nrc_lon = -75.62;
        burnside_lat = 45.5048;
        burnside_lon = -73.5749;
        inuvik_lat = 68.1832;  
        inuvik_lon = -133.2840; 
        radar_lat = 45.4241;
        radar_lon = -73.9377;
        
        % PONEX (Inuvik): the AERI config kept the SSEC Madison coordinates, so the
        % file lat/lon/alt are wrong. Use the surveyed site position instead.
        coords_from_site = false;
        if contains(lower(aeri_file), 'ponex')
            ponex_lat = 68 + 18/60 + 31.53/3600;
            ponex_lon = -(133 + 28/60 + 40.32/3600);
            ponex_alt = 60;
            if abs(lat - ponex_lat) > tolerance || abs(lon - ponex_lon) > tolerance
                warning('PONEX file has lat=%.4f, lon=%.4f; replacing with site position %.4f, %.4f, %g m.', lat, lon, ponex_lat, ponex_lon, ponex_alt);
            end
            lat = ponex_lat;
            lon = ponex_lon;
            altitude = ponex_alt;
            coords_from_site = true;
            location = 'ponex';
            serial = '125';
        elseif abs(lat - 43.0706) < tolerance && abs(lon + 89.4072) < tolerance && ...
                (contains(lower(aeri_file), 'gault') || contains(lower(aeri_file), 'burnside'))
            % first months at Gault (2023) and Burnside (2022-2023): the AERI config still had
            % the SSEC Madison coordinates. Use the site position, as in the later files.
            if contains(lower(aeri_file), 'gault')
                location = 'gault'; serial = '125';
                site_pos = [45.53502, -73.14901, 132];
            else
                location = 'burnside'; serial = '124';
                site_pos = [45.5048, -73.5749, 97];
            end
            warning('%s file has the Madison coordinates (lat=%.4f, lon=%.4f); replacing with site position %.4f, %.4f, %g m.', location, lat, lon, site_pos(1), site_pos(2), site_pos(3));
            lat = site_pos(1);
            lon = site_pos(2);
            altitude = site_pos(3);
            coords_from_site = true;
        elseif abs(lat - gault_lat) < tolerance && abs(lon - gault_lon) < tolerance
            location = 'gault';
            serial = '125';
        elseif abs(lat - nrc_lat) < tolerance && abs(lon - nrc_lon) < tolerance
            location = 'nrc';
            serial = '122';
        elseif abs(lat - burnside_lat) < tolerance && abs(lon - burnside_lon) < tolerance
            location = 'burnside';
            serial = '124';
        elseif abs(lat - inuvik_lat) < tolerance && abs(lon - inuvik_lon) < tolerance
            location = 'inuvik';
            serial = '125';
        elseif abs(lat - radar_lat) < tolerance && abs(lon - radar_lon) < tolerance
            location = 'radar';
            serial = '122';
        else
            % Unknown location - use generic identifier and continue processing
            location = sprintf('unknown_%.4f_%.4f', abs(lat), abs(lon));
            serial = 'UNK';
            warning('Unknown location for coordinates (lat=%.4f, lon=%.4f) in file: %s. Proceeding with location=''%s''.', lat, lon, aeri_file, location);
        end
        
        % The serial now follows the instrumentfrom the inst.id if available, else from the data folder of that unit.
        unit_serial = instrumentSerial(aeri_files(i).folder);
        if ~isempty(unit_serial)
            serial = unit_serial;
        end

        if coords_from_site
            coord_note = 'Stationary instrument; constant across DATETIME. Surveyed site position (the AERI configuration had wrong coordinates).';
        else
            coord_note = 'Stationary instrument; constant across DATETIME.';
        end

        % Warning about verifying location metadata
        fprintf('\n[LOCATION INFO] File: %s\n', aeri_files(i).name);
        fprintf('  Location: %s (Serial: %s)\n', location, serial);
        fprintf('  Lat: %.4f°, Lon: %.4f°, Alt: %.1f m\n', lat, lon, altitude);
        fprintf('  WARNING: Verify lat/lon/altitude are correct if instrument was recently moved!\n');

        % Extract date information from the RNC filename
        [~, aeri_basename, ~] = fileparts(aeri_files(i).name);
        date_part = regexp(aeri_basename, '\d+', 'match'); % all digit runs in name

        if isempty(date_part)
            warning('Could not extract date from AERI file: %s - Skipping', aeri_file);
            continue;
        end

        date_part = date_part{1}; % take first match, e.g. '241003' or '20241003'

        % Handle 6-digit vs 8-digit style (QC files often have yyyyMMdd)
        if length(date_part) == 6
            % e.g. '241003' -> '20241003' for QC
            date_part_for_qc = ['20', date_part];
        else
            date_part_for_qc = date_part;
        end

        aeri_parent_folder = fileparts(aeri_files(i).folder);

        qc_file = '';
        for j = 1:length(qc_files)
            this_qc_fullpath = fullfile(qc_files(j).folder, qc_files(j).name);
            qc_parent_folder = fileparts(qc_files(j).folder);

            if strcmp(aeri_parent_folder, qc_parent_folder) && ...
               contains(qc_files(j).name, [date_part_for_qc, 'QC'])
                qc_file = this_qc_fullpath;
                break;
            end
        end

        % without a QC file (Armory quality_control failed) the file is still written,
        % with FLAG.MEASUREMENT.QUALITY set to its fill value
        have_qc = ~isempty(qc_file);
        if ~have_qc
            warning('No QC file found for %s at site %s on %s - QC flags set to fill value', aeri_file, location, date_part_for_qc);
        end

        sum_file = '';
        for j = 1:length(sum_files)
            this_sum_fullpath = fullfile(sum_files(j).folder, sum_files(j).name);
            sum_parent_folder = fileparts(sum_files(j).folder);

            if strcmp(aeri_parent_folder, sum_parent_folder) && ...
               contains(sum_files(j).name, [date_part, '_sum'])
                sum_file = this_sum_fullpath;
                break;
            end
        end

        if isempty(sum_file)
            warning('No summary file found for %s at site %s on %s - Skipping', aeri_file, location, date_part);
            continue;
        end

        f1_file = '';
        if doBiasVars
            for j = 1:length(f1_files)
                this_f1_fullpath = fullfile(f1_files(j).folder, f1_files(j).name);
                f1_parent_folder = fileparts(f1_files(j).folder);

                if strcmp(aeri_parent_folder, f1_parent_folder) && ...
                   contains(f1_files(j).name, [date_part, 'F1'])
                    f1_file = this_f1_fullpath;
                    break;
                end
            end
        end

        fprintf('\n[FILE SELECTION]\n');
        fprintf('  Site:        %s\n', location);
        fprintf('  AERI file:   %s\n', aeri_file);
        fprintf('  QC file:     %s\n', qc_file);
        fprintf('  SUM file:    %s\n\n', sum_file);

        % Read AERI data
        aeri_basetime = ncread(aeri_file, 'base_time');
        aeri_timeoff = ncread(aeri_file, 'time_offset');
        rad = ncread(aeri_file, 'mean_rad');
        wnum = ncread(aeri_file, 'wnum1');

        % Read QC data
        if have_qc
            qc_basetime = ncread(qc_file, 'base_time');
            qc_timeoff = ncread(qc_file, 'time_offset');
        end

        % Read summary data
        sum_basetime = ncread(sum_file, 'base_time');
        sum_timeoff = ncread(sum_file, 'time_offset');
        skyNENch1 = ncread(sum_file, 'SkyNENch1');
        respSpecAVGch1 = ncread(sum_file, 'ResponsivitySpectralAveragesCh1');
        if withCh2
            skyNENch2 = ncread(sum_file, 'SkyNENch2');
            respSpecAVGch2 = ncread(sum_file, 'ResponsivitySpectralAveragesCh2');
            sum_wnum2 = ncread(sum_file, 'wnum2');
        end
        ABB_apex_temp = ncread(sum_file, 'ABBapexTemp');
        sum_wnum = ncread(sum_file, 'wnum1');
        sceneViewDuration = ncread(sum_file, 'sceneViewDuration');
        FFOVhalfAngle = ncread(sum_file, 'FFOVhalfAngle');
        outsideAirTemp = ncread(sum_file, 'outsideAirTemp');
        atmosphericPressure = ncread(sum_file, 'atmosphericPressure');

        if debugTemp
           airNearInterferometerTemp = ncread(sum_file, 'airNearInterferometerTemp');
           interferometerWindowTemp = ncread(sum_file, 'interferometerWindowTemp');
           SCEtemp = ncread(sum_file, 'SCEtemp');
        end

        % Combine base_time and time_offset to get full timestamps in seconds
        aeri_seconds = double(aeri_timeoff) + double(aeri_basetime);
        sum_seconds = double(sum_timeoff) + double(sum_basetime);
        if have_qc
            qc_seconds = double(qc_timeoff) + double(qc_basetime);
        else
            qc_seconds = sum_seconds;
        end

        % Check if timestamps are in milliseconds instead of seconds
        if aeri_seconds(1) > 2e12  % If timestamp is larger than year 2033 in seconds
            fprintf('Timestamps appear to be in milliseconds, converting to seconds\n');
            aeri_seconds = aeri_seconds / 1000;
            qc_seconds = qc_seconds / 1000;
            sum_seconds = sum_seconds / 1000;
        end

        max_time_diff = 1; % maximum allowed time difference in seconds between files

        % First find close matches between QC and Summary data
        [match_indices_qc, match_indices_sum] = findCloseTimestamps(qc_seconds, sum_seconds, max_time_diff);

        if isempty(match_indices_qc)
            warning('No close timestamp matches found between QC and summary data for file: %s - Skipping', aeri_file);
            continue;
        end

        % Then find close matches between AERI and matched QC data
        matched_qc_seconds = qc_seconds(match_indices_qc);
        [match_indices_aeri, indices_into_matched_qc] = findCloseTimestamps(aeri_seconds, matched_qc_seconds, max_time_diff);

        if isempty(match_indices_aeri)
            warning('No close timestamp matches found between AERI and QC data for file: %s - Skipping', aeri_file);
            continue;
        end

        % Determine final indices for all three datasets
        pos_aeri = match_indices_aeri;
        pos_qc = match_indices_qc(indices_into_matched_qc);
        pos_sum = match_indices_sum(indices_into_matched_qc);

        % Use AERI timestamps as the reference
        common_seconds = aeri_seconds(pos_aeri);
        rad = rad(:, pos_aeri);
        dates = datetime(common_seconds, 'ConvertFrom', 'posixtime');
        skyNENch1 = skyNENch1(:, pos_sum);
        respSpecAVGch1 = respSpecAVGch1(:, pos_sum);

        % Channel 2: C2 spectra matched to the channel 1 times; added after channel 1 (the first C2
        % point repeats the last C1 point at 1799.86 cm-1 and is dropped). Times with no C2 spectrum
        % get the fill value.
        n_ch1 = length(wnum);
        if withCh2
            c2_file = strrep(aeri_file, 'C1_rnc.nc', 'C2_rnc.nc');
            if ~isfile(c2_file)
                warning('No C2 file %s: channel 2 is skipped for this day.', c2_file);
                withCh2_day = false;
            else
                withCh2_day = true;
                c2_seconds = double(ncread(c2_file, 'time_offset')) + double(ncread(c2_file, 'base_time'));
                if c2_seconds(1) > 2e12, c2_seconds = c2_seconds / 1000; end
                rad2 = ncread(c2_file, 'mean_rad');
                wnum2 = ncread(c2_file, 'wnum1');
                keep2 = wnum2 > wnum(end) + 0.1;
                [i_c1, i_c2] = findCloseTimestamps(common_seconds, c2_seconds, max_time_diff);
                rad2_matched = -9999 * ones(nnz(keep2), length(common_seconds));
                rad2_matched(:, i_c1) = rad2(keep2, i_c2);
                fprintf('Channel 2: %d of %d spectra matched in time\n', length(i_c1), length(common_seconds));
                wnum = [wnum; wnum2(keep2)];
                rad = [rad; rad2_matched];
                skyNENch2 = skyNENch2(:, pos_sum);
                respSpecAVGch2 = respSpecAVGch2(:, pos_sum);
            end
        else
            withCh2_day = false;
        end
        ABB_apex_temp = ABB_apex_temp(pos_sum);
        sceneViewDuration = sceneViewDuration(pos_sum);
        FFOVhalfAngle = FFOVhalfAngle(pos_sum);
        outsideAirTemp = outsideAirTemp(pos_sum);
        atmosphericPressure = atmosphericPressure(pos_sum);

        % Full-angle field of view in mrad; constant per instrument (FFOVhalfAngle does not vary over a day)
        radiance_fov_mrad = FFOVhalfAngle(1) * 2 * 1000;

        if debugTemp
            airNearInterferometerTemp = airNearInterferometerTemp(pos_sum);
            interferometerWindowTemp = interferometerWindowTemp(pos_sum);
            SCEtemp = SCEtemp(pos_sum);
        end

        if doBiasVars
            % 1. Read from SUM
            sceneMirrorTemp = ncread(sum_file, 'sceneMirrorTemp');
            sceneMirror_aligned = sceneMirrorTemp(pos_sum);
            enclosureRH = ncread(sum_file, 'interferometerEnclosureRelativeHumidity');
            enclosureRH_aligned = enclosureRH(pos_sum);
            coolerCurrent = ncread(sum_file, 'coolerCurrent');
            coolerCurrent_aligned = coolerCurrent(pos_sum);

            % 2. Read auxiliary temperatures from AERI C1 file directly
            c1_temp_vars = {
                'detectorTemp', 'motorDriverTemp', 'rackAmbientTemp', ...
                'coolerExpanderTemp', 'coolerCompressorTemp', 'mirrorMotorTemp', ...
                'airNearBBsTemp', 'HBBbottomTemp', 'HBBapexTemp', ...
                'HBBtopTemp', 'ABBbottomTemp', 'ABBapexTemp', 'ABBtopTemp', 'NBBbottomTemp', 'NBBapexTemp', ...
                'calibrationHBBtemp', 'calibrationCBBtemp', 'calibrationAmbientTemp'
            };
            
            bias_temps = struct();
            c1_temp_desc = cell(size(c1_temp_vars));
            for v = 1:length(c1_temp_vars)
                c1_temp_desc{v} = srcLongname(aeri_file, c1_temp_vars{v}, c1_temp_vars{v});
                try
                    tmp_data = ncread(aeri_file, c1_temp_vars{v});
                    bias_temps.(c1_temp_vars{v}) = tmp_data(pos_aeri);
                catch
                    warning('Could not read %s from AERI file. Filling with NaNs.', c1_temp_vars{v});
                    bias_temps.(c1_temp_vars{v}) = nan(size(pos_aeri));
                end
            end

            % Setup arrays holding NaN where no match exists
            BBsupport_aligned = nan(size(common_seconds));
            encoder_aligned = nan(size(common_seconds));
            apex_aligned = nan(size(common_seconds));
            botrim_aligned = nan(size(common_seconds));

            % 3. Read from F1 if it exists
            if ~isempty(f1_file)
                f1_basetime = ncread(f1_file, 'base_time');
                f1_timeoff = ncread(f1_file, 'time_offset');
                f1_seconds = double(f1_timeoff) + double(f1_basetime);
                
                if f1_seconds(1) > 2e12
                    f1_seconds = f1_seconds / 1000;
                end
                
                BBsupportStructureTemp = ncread(f1_file, 'BBsupportStructureTemp');
                sceneMirPosEncoder = ncread(f1_file, 'sceneMirPosEncoder');
                ref1BlackbodyApexTemp = ncread(f1_file, 'ref1BlackbodyApexTemp');
                ref1BlackbodyBottomRimTemp = ncread(f1_file, 'ref1BlackbodyBottomRimTemp');
                
                % Ensure they share the common time resolution using nearest-neighbor interpolation
                for t = 1:length(common_seconds)
                    [min_diff, f1_idx] = min(abs(f1_seconds - common_seconds(t)));
                    if min_diff <= 60
                        BBsupport_aligned(t) = BBsupportStructureTemp(f1_idx);
                        encoder_aligned(t) = sceneMirPosEncoder(f1_idx);
                        apex_aligned(t) = ref1BlackbodyApexTemp(f1_idx);
                        botrim_aligned(t) = ref1BlackbodyBottomRimTemp(f1_idx);
                    end
                end
            end
        end
        
        ABB_apex_temp = ABB_apex_temp(:);  % Forces it to column vector
        ABB_apex_temp_2D = repmat(ABB_apex_temp.', length(wnum), 1);
        Rad_ABB = planck_aeri_t_to_b(wnum, ABB_apex_temp_2D);
        absoluteCalError = 0.01.*Rad_ABB./3; % 1% of the radiance is 3 sigma

        % Interpolate skyNENch1 and respSpecAVGch1 to match AERI data wnum resolution
        skyNENch1_interp = interp1(sum_wnum, skyNENch1, wnum(1:n_ch1), 'linear', 'extrap');
        respSpecAVGch1_interp = interp1(sum_wnum, respSpecAVGch1, wnum(1:n_ch1), 'linear', 'extrap');
        if withCh2_day
            % channel 2 values on the channel 2 wavenumbers, after channel 1 (variable names kept)
            skyNENch1_interp = [skyNENch1_interp; interp1(sum_wnum2, skyNENch2, wnum(n_ch1+1:end), 'linear', 'extrap')];
            respSpecAVGch1_interp = [respSpecAVGch1_interp; interp1(sum_wnum2, respSpecAVGch2, wnum(n_ch1+1:end), 'linear', 'extrap')];
        end

        % Process flag statistics for this file
        file_flag_counts = struct();
        file_flag_percentages = struct();

        % Read and process each flag
        for k = 1:length(flag_names) * have_qc
            try
                current_flag = ncread(qc_file, flag_names{k});
                current_flag = current_flag(pos_qc);

                % Count flags for this file
                file_flag_counts.(flag_names{k}) = sum(current_flag > 0);
                file_flag_percentages.(flag_names{k}) = (file_flag_counts.(flag_names{k}) / length(current_flag)) * 100;

                % Aggregate overall flag counts
                if ~isfield(overall_flag_counts, flag_names{k})
                    overall_flag_counts.(flag_names{k}) = 0;
                end
                overall_flag_counts.(flag_names{k}) = overall_flag_counts.(flag_names{k}) + file_flag_counts.(flag_names{k});
            catch ME
                warning('Could not read flag: %s. Error: %s', flag_names{k}, ME.message);
            end
        end

        % Create a structure to store ALL flags for each timestamp (not just filtering ones)
        flag_details = zeros(length(flag_names), length(pos_qc));

        for k = 1:length(flag_names) * have_qc
            try
                current_flag = ncread(qc_file, flag_names{k});
                current_flag = current_flag(pos_qc);
                flag_details(k, :) = current_flag > 0;
            catch ME
                warning('Could not read flag: %s. Error: %s', flag_names{k}, ME.message);
                % Set to 0 (no flag) if flag cannot be read
                flag_details(k, :) = false(1, length(pos_qc));
            end
        end

        % Combine the per-test binary flags into a single bitmask per timestamp
        flag_bitmask = double(flag_masks) * flag_details;
        if ~have_qc
            flag_bitmask(:) = -1;
        end

        % Update total observations
        total_observations = total_observations + length(pos_qc);
        disp(total_observations);

        % Save the data for the day
        if nargin < 3
            disp('No output format specified. Saving in GEOMS format only.');
            mat = false;
            nc = true;
        end

        if mat
            % For .mat files, create a subdirectory in the AE folder
            aeri_parent_dir = fileparts(aeri_files(i).folder);
            mat_output_dir = fullfile(aeri_parent_dir, 'output', location);
            if ~exist(mat_output_dir, 'dir')
                mkdir(mat_output_dir);
            end
            daily_output_filename = fullfile(mat_output_dir, sprintf('AERI_%s_%s.mat', location, date_part));
            
            save_vars = {'rad', 'dates', 'wnum', ...
                'skyNENch1_interp', 'respSpecAVGch1_interp','absoluteCalError', ...
                'flag_details', 'flag_names', ...
                'file_flag_counts', 'file_flag_percentages', 'MOPD', ...
                'sceneViewDuration', 'radiance_fov_mrad', 'outsideAirTemp', 'atmosphericPressure'};

            if debugTemp
                if exist('airNearInterferometerTemp', 'var'), save_vars = [save_vars, {'airNearInterferometerTemp'}]; end
                if exist('interferometerWindowTemp', 'var'), save_vars = [save_vars, {'interferometerWindowTemp'}]; end
                if exist('SCEtemp', 'var'), save_vars = [save_vars, {'SCEtemp'}]; end
            end

            if doBiasVars
                if exist('sceneMirror_aligned', 'var'), save_vars = [save_vars, {'sceneMirror_aligned'}]; end
                if exist('enclosureRH_aligned', 'var'), save_vars = [save_vars, {'enclosureRH_aligned'}]; end
                if exist('coolerCurrent_aligned', 'var'), save_vars = [save_vars, {'coolerCurrent_aligned'}]; end
                if exist('BBsupport_aligned', 'var'), save_vars = [save_vars, {'BBsupport_aligned'}]; end
                if exist('encoder_aligned', 'var'), save_vars = [save_vars, {'encoder_aligned'}]; end
                if exist('apex_aligned', 'var'), save_vars = [save_vars, {'apex_aligned'}]; end
                if exist('botrim_aligned', 'var'), save_vars = [save_vars, {'botrim_aligned'}]; end
                if exist('bias_temps', 'var'), save_vars = [save_vars, {'bias_temps'}]; end
            end

            save(daily_output_filename, save_vars{:}, '-v7.3');
            fprintf('Daily AERI data saved to: %s\n', daily_output_filename);
        end

        if nc
            % Construct GEOMS-compliant file name
            location = upper(location); 
            affiliation_acronym = 'MCGILL'; 
            data_location = location; 
            data_file_version = '001'; 
            data_discipline = 'ATMOSPHERIC.PHYSICS;INSITU;GROUNDBASED'; 
            data_source = sprintf('AERI_MCGILL%s', serial); 

            % Use matched timestamps
            time_seconds = common_seconds;
            
            % Create ISO 8601 date-time strings for global attributes (GEOMS requirement)
            start_dt = datetime(time_seconds(1), 'ConvertFrom', 'posixtime', 'TimeZone', 'UTC');
            stop_dt = datetime(time_seconds(end), 'ConvertFrom', 'posixtime', 'TimeZone', 'UTC');
            start_datestr_iso = datestr(start_dt, 'yyyymmddTHHMMSSZ');
            stop_datestr_iso = datestr(stop_dt, 'yyyymmddTHHMMSSZ');

            start_datestr_filename = lower(start_datestr_iso);
            stop_datestr_filename = lower(stop_datestr_iso);

            % EarthCARE (ECALOT / AOID39821) campaign metadata: applies only to the
            % Ottawa-area cal/val sites (not RADAR or INUVIK), Sept 2024 through June 2025
            earthcare_site_map = containers.Map({'NRC', 'GAULT', 'BURNSIDE'}, {'OTTAWA.CYOW', 'GAULT', 'MONTREAL'});
            earthcare_start = datetime(2024, 9, 1, 'TimeZone', 'UTC');
            earthcare_end = datetime(2025, 6, 30, 23, 59, 59, 'TimeZone', 'UTC');
            is_earthcare = isKey(earthcare_site_map, location) && start_dt >= earthcare_start && start_dt <= earthcare_end;

            if is_earthcare
                data_location = earthcare_site_map(location);
            end

            aeri_parent_dir = fileparts(aeri_files(i).folder); % Get AE* folder
            nc_output_dir = fullfile(aeri_parent_dir, 'output');
            if ~exist(nc_output_dir, 'dir')
                mkdir(nc_output_dir);
            end

            % Construct GEOMS-compliant filename
            nc_output_filename = fullfile(nc_output_dir, sprintf('%s_%s_%s_%s_%s_%s_%s.nc', ...
                'groundbased', 'aeri', sprintf('mcgill%s', serial), ...
                lower(data_location), start_datestr_filename, ...
                stop_datestr_filename, data_file_version)); 
                
            if exist(nc_output_filename, 'file')
                delete(nc_output_filename);
                fprintf('Deleted existing file: %s\n', nc_output_filename);
            end
            if length(nc_output_filename) > 256
                warning('FILE_NAME exceeds 256 characters; truncating');
                nc_output_filename = nc_output_filename(1:256);
            end

            % Create and write to netCDF file
            ncid = netcdf.create(nc_output_filename, 'NETCDF4'); 

            % Define dimensions for the variables
            time_dimid = netcdf.defDim(ncid, 'DATETIME', length(time_seconds));
            wnum_dimid = netcdf.defDim(ncid, 'WAVENUMBER', length(wnum));
            surftemp_source_str = 'AERI outsideAirTemp sensor, hatch opening, not a dedicated 2 m surface station.';
            surfpres_source_str = 'AERI atmosphericPressure sensor, housed in the instrument electronics enclosure.';
            surftemp_strlen_dimid = netcdf.defDim(ncid, sprintf('STRING_%d', length(surftemp_source_str)), length(surftemp_source_str));
            surfpres_strlen_dimid = netcdf.defDim(ncid, sprintf('STRING_%d', length(surfpres_source_str)), length(surfpres_source_str));

            % Define variables
            time_varid = netcdf.defVar(ncid, 'DATETIME', 'double', time_dimid);
            integtime_varid = netcdf.defVar(ncid, 'INTEGRATION.TIME', 'float', time_dimid);
            lat_varid = netcdf.defVar(ncid, 'LATITUDE.INSTRUMENT', 'float', time_dimid);
            lon_varid = netcdf.defVar(ncid, 'LONGITUDE.INSTRUMENT', 'float', time_dimid);
            alt_varid = netcdf.defVar(ncid, 'ALTITUDE.INSTRUMENT', 'float', time_dimid);
            wnum_varid = netcdf.defVar(ncid, 'WAVENUMBER', 'float', wnum_dimid);
            rad_varid = netcdf.defVar(ncid, 'RADIANCE', 'float', [wnum_dimid, time_dimid]);
            skynen_varid = netcdf.defVar(ncid, 'RADIANCE_NOISE.EQUIVALENT', 'float', [wnum_dimid, time_dimid]);
            calerror_varid = netcdf.defVar(ncid, 'RADIANCE_CALIBRATION.UNCERTAINTY', 'float', [wnum_dimid, time_dimid]);
            fov_varid = netcdf.defVar(ncid, 'RADIANCE_FOV', 'float', []);
            resp_varid = netcdf.defVar(ncid, 'RESPONSIVITY_SPECTRAL', 'float', [wnum_dimid, time_dimid]);
            flag_details_varid = netcdf.defVar(ncid, 'FLAG.MEASUREMENT.QUALITY', 'int', time_dimid);
            mopd_varid = netcdf.defVar(ncid, 'PATH.DIFFERENCE_MAXIMUM', 'float', []);
            surftemp_varid = netcdf.defVar(ncid, 'SURFACE.TEMPERATURE', 'float', time_dimid);
            surftemp_src_varid = netcdf.defVar(ncid, 'SURFACE.TEMPERATURE_SOURCE', 'char', surftemp_strlen_dimid);
            surfpres_varid = netcdf.defVar(ncid, 'SURFACE.PRESSURE', 'float', time_dimid);
            surfpres_src_varid = netcdf.defVar(ncid, 'SURFACE.PRESSURE_SOURCE', 'char', surfpres_strlen_dimid);

            if debugTemp
               airtemp_varid = netcdf.defVar(ncid, 'airNearInterferometerTemp', 'float', time_dimid);
               windowtemp_varid = netcdf.defVar(ncid, 'interferometerWindowTemp', 'float', time_dimid);
               scetemp_varid = netcdf.defVar(ncid, 'SCEtemp', 'float', time_dimid);
            end

            if doBiasVars
                sceneMir_id = netcdf.defVar(ncid, 'sceneMirrorTemp', 'float', time_dimid);
                encRH_id = netcdf.defVar(ncid, 'interferometerEnclosureRelativeHumidity', 'float', time_dimid);
                coolI_id = netcdf.defVar(ncid, 'coolerCurrent', 'float', time_dimid);
                bbsup_id = netcdf.defVar(ncid, 'BBsupportStructureTemp', 'float', time_dimid);
                enc_id = netcdf.defVar(ncid, 'sceneMirPosEncoder', 'float', time_dimid);
                bbApex_id = netcdf.defVar(ncid, 'ref1BlackbodyApexTemp', 'float', time_dimid);
                bbBot_id = netcdf.defVar(ncid, 'ref1BlackbodyBottomRimTemp', 'float', time_dimid);
                
                c1_temp_ids = zeros(1, length(c1_temp_vars));
                for v = 1:length(c1_temp_vars)
                    c1_temp_ids(v) = netcdf.defVar(ncid, c1_temp_vars{v}, 'float', time_dimid);
                end
            end

            % Define variable attributes
            % DATETIME
            netcdf.putAtt(ncid, time_varid, 'VAR_NAME', 'DATETIME');
            netcdf.putAtt(ncid, time_varid, 'VAR_DESCRIPTION', 'Mean time of the measurement sequence used for each retrieval; defined relative to reference datetime of Jan. 1 2000 at 0:00:00');
            netcdf.putAtt(ncid, time_varid, 'VAR_NOTES', 'Center of the scan (AERI summary file Time/timeHHMMSS: "Time at center of AERI sky observation period"). Start/stop = DATETIME +/- INTEGRATION.TIME/2.');
            netcdf.putAtt(ncid, time_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
            netcdf.putAtt(ncid, time_varid, 'VAR_DEPEND', 'DATETIME');
            netcdf.putAtt(ncid, time_varid, 'VAR_DATA_TYPE', 'DOUBLE');
            netcdf.putAtt(ncid, time_varid, 'VAR_UNITS', 'MJD2K');
            netcdf.putAtt(ncid, time_varid, 'VAR_SI_CONVERSION', '0.0;86400.0;s');
            min_mjd2k = posix_to_mjd2k(min(time_seconds));
            max_mjd2k = posix_to_mjd2k(max(time_seconds));
            netcdf.putAtt(ncid, time_varid, 'VAR_VALID_MIN', double(min_mjd2k));
            netcdf.putAtt(ncid, time_varid, 'VAR_VALID_MAX', double(max_mjd2k));
            netcdf.putAtt(ncid, time_varid, 'VAR_FILL_VALUE', double(-9999.0));

            % INTEGRATION.TIME
            netcdf.putAtt(ncid, integtime_varid, 'VAR_NAME', 'INTEGRATION.TIME');
            netcdf.putAtt(ncid, integtime_varid, 'VAR_DESCRIPTION', 'Scan duration');
            netcdf.putAtt(ncid, integtime_varid, 'VAR_NOTES', 'From sceneViewDuration in the AERI summary file; varies scan to scan.');
            netcdf.putAtt(ncid, integtime_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
            netcdf.putAtt(ncid, integtime_varid, 'VAR_DEPEND', 'DATETIME');
            netcdf.putAtt(ncid, integtime_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, integtime_varid, 'VAR_UNITS', 's');
            netcdf.putAtt(ncid, integtime_varid, 'VAR_SI_CONVERSION', '0.0;1.0;s');
            netcdf.putAtt(ncid, integtime_varid, 'VAR_VALID_MIN', single(0.0));
            netcdf.putAtt(ncid, integtime_varid, 'VAR_VALID_MAX', single(300.0));
            netcdf.putAtt(ncid, integtime_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % LATITUDE.INSTRUMENT
            netcdf.putAtt(ncid, lat_varid, 'VAR_NAME', 'LATITUDE.INSTRUMENT');
            netcdf.putAtt(ncid, lat_varid, 'VAR_DESCRIPTION', 'Inst. geolocation. Latitude north (decimal degrees) of the location of the instrument (+ for north; - for south)');
            netcdf.putAtt(ncid, lat_varid, 'VAR_NOTES', coord_note);
            netcdf.putAtt(ncid, lat_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
            netcdf.putAtt(ncid, lat_varid, 'VAR_DEPEND', 'DATETIME');
            netcdf.putAtt(ncid, lat_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, lat_varid, 'VAR_UNITS', 'deg');
            netcdf.putAtt(ncid, lat_varid, 'VAR_SI_CONVERSION', '0.0;1.74533E-2;rad');
            netcdf.putAtt(ncid, lat_varid, 'VAR_VALID_MIN', single(-90.0));
            netcdf.putAtt(ncid, lat_varid, 'VAR_VALID_MAX', single(90.0));
            netcdf.putAtt(ncid, lat_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % LONGITUDE.INSTRUMENT
            netcdf.putAtt(ncid, lon_varid, 'VAR_NAME', 'LONGITUDE.INSTRUMENT');
            netcdf.putAtt(ncid, lon_varid, 'VAR_DESCRIPTION', 'Inst. geolocation. Longitude east (decimal degrees) of the location of the instrument (+ for east; - for west)');
            netcdf.putAtt(ncid, lon_varid, 'VAR_NOTES', coord_note);
            netcdf.putAtt(ncid, lon_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
            netcdf.putAtt(ncid, lon_varid, 'VAR_DEPEND', 'DATETIME');
            netcdf.putAtt(ncid, lon_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, lon_varid, 'VAR_UNITS', 'deg');
            netcdf.putAtt(ncid, lon_varid, 'VAR_SI_CONVERSION', '0.0;1.74533E-2;rad');
            netcdf.putAtt(ncid, lon_varid, 'VAR_VALID_MIN', single(-180.0));
            netcdf.putAtt(ncid, lon_varid, 'VAR_VALID_MAX', single(180.0));
            netcdf.putAtt(ncid, lon_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % ALTITUDE.INSTRUMENT
            netcdf.putAtt(ncid, alt_varid, 'VAR_NAME', 'ALTITUDE.INSTRUMENT');
            netcdf.putAtt(ncid, alt_varid, 'VAR_DESCRIPTION', 'Inst. geolocation. Altitude of the instrument relative to the location site');
            netcdf.putAtt(ncid, alt_varid, 'VAR_NOTES', coord_note);
            netcdf.putAtt(ncid, alt_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
            netcdf.putAtt(ncid, alt_varid, 'VAR_DEPEND', 'DATETIME');
            netcdf.putAtt(ncid, alt_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, alt_varid, 'VAR_UNITS', 'm');
            netcdf.putAtt(ncid, alt_varid, 'VAR_SI_CONVERSION', '0.0;1.0;m');
            netcdf.putAtt(ncid, alt_varid, 'VAR_VALID_MIN', single(-500.0));
            netcdf.putAtt(ncid, alt_varid, 'VAR_VALID_MAX', single(10000.0));
            netcdf.putAtt(ncid, alt_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % WAVENUMBER
            netcdf.putAtt(ncid, wnum_varid, 'VAR_NAME', 'WAVENUMBER');
            netcdf.putAtt(ncid, wnum_varid, 'VAR_DESCRIPTION', 'Spectral wavenumber');
            if withCh2_day
                netcdf.putAtt(ncid, wnum_varid, 'VAR_NOTES', sprintf('Channel 1 (C1 file, %.2f-%.2f cm-1, %d points) then channel 2 (C2 file, %.2f-%.2f cm-1)', wnum(1), wnum(n_ch1), n_ch1, wnum(n_ch1+1), wnum(end)));
            else
                netcdf.putAtt(ncid, wnum_varid, 'VAR_NOTES', ' ');
            end
            netcdf.putAtt(ncid, wnum_varid, 'VAR_SIZE', sprintf('%d', length(wnum)));
            netcdf.putAtt(ncid, wnum_varid, 'VAR_DEPEND', 'WAVENUMBER');
            netcdf.putAtt(ncid, wnum_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, wnum_varid, 'VAR_UNITS', 'cm-1');
            netcdf.putAtt(ncid, wnum_varid, 'VAR_SI_CONVERSION', '0.0;1.0E2;m-1');
            netcdf.putAtt(ncid, wnum_varid, 'VAR_VALID_MIN', single(min(wnum)));
            netcdf.putAtt(ncid, wnum_varid, 'VAR_VALID_MAX', single(max(wnum)));
            netcdf.putAtt(ncid, wnum_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % RADIANCE
            netcdf.putAtt(ncid, rad_varid, 'VAR_NAME', 'RADIANCE');
            netcdf.putAtt(ncid, rad_varid, 'VAR_DESCRIPTION', 'Calibrated Atmospheric Radiance');
            netcdf.putAtt(ncid, rad_varid, 'VAR_NOTES', 'Atmospheric infrared radiance spectra. Use FLAG.MEASUREMENT.QUALITY to filter data based on quality control flags. Details about the flags can be found at https://gitlab.ssec.wisc.edu/aeri/aeri_quality_control');
            netcdf.putAtt(ncid, rad_varid, 'VAR_SIZE', sprintf('%d;%d', length(time_seconds), length(wnum)));
            netcdf.putAtt(ncid, rad_varid, 'VAR_DEPEND', 'DATETIME;WAVENUMBER');
            netcdf.putAtt(ncid, rad_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, rad_varid, 'VAR_UNITS', 'mW m-2 sr-1 cm-1');
            netcdf.putAtt(ncid, rad_varid, 'VAR_SI_CONVERSION', '0.0;0.1;kg m-1 sr-1 s-3');
            netcdf.putAtt(ncid, rad_varid, 'VAR_VALID_MIN', single(-100.0));
            netcdf.putAtt(ncid, rad_varid, 'VAR_VALID_MAX', single(1000.0));
            netcdf.putAtt(ncid, rad_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % RADIANCE_NOISE.EQUIVALENT
            netcdf.putAtt(ncid, skynen_varid, 'VAR_NAME', 'RADIANCE_NOISE.EQUIVALENT');
            netcdf.putAtt(ncid, skynen_varid, 'VAR_DESCRIPTION', 'Sky noise equivalent radiance (NESR)');
            if withCh2_day
                netcdf.putAtt(ncid, skynen_varid, 'VAR_NOTES', 'SkyNENch1 (channel 1) and SkyNENch2 (channel 2) values interpolated to match radiance wavenumbers');
            else
                netcdf.putAtt(ncid, skynen_varid, 'VAR_NOTES', 'SkyNENch1 values interpolated to match radiance wavenumbers');
            end
            netcdf.putAtt(ncid, skynen_varid, 'VAR_SIZE', sprintf('%d;%d', length(time_seconds), length(wnum)));
            netcdf.putAtt(ncid, skynen_varid, 'VAR_DEPEND', 'DATETIME;WAVENUMBER');
            netcdf.putAtt(ncid, skynen_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, skynen_varid, 'VAR_UNITS', 'mW m-2 sr-1 cm-1');
            netcdf.putAtt(ncid, skynen_varid, 'VAR_SI_CONVERSION', '0.0;0.1;kg m-1 sr-1 s-3');
            netcdf.putAtt(ncid, skynen_varid, 'VAR_VALID_MIN', single(0.0));
            netcdf.putAtt(ncid, skynen_varid, 'VAR_VALID_MAX', single(1e5));
            netcdf.putAtt(ncid, skynen_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % RESPONSIVITY_SPECTRAL
            netcdf.putAtt(ncid, resp_varid, 'VAR_NAME', 'RESPONSIVITY_SPECTRAL');
            netcdf.putAtt(ncid, resp_varid, 'VAR_DESCRIPTION', 'Responsivity spectral averages');
            if withCh2_day
                netcdf.putAtt(ncid, resp_varid, 'VAR_NOTES', 'ResponsivitySpectralAveragesCh1 (channel 1) and ResponsivitySpectralAveragesCh2 (channel 2) interpolated to radiance wavenumbers, in counts per mW-1 m2 sr cm.');
            else
                netcdf.putAtt(ncid, resp_varid, 'VAR_NOTES', 'ResponsivitySpectralAveragesCh1 interpolated to radiance wavenumbers, in counts per mW-1 m2 sr cm.');
            end
            netcdf.putAtt(ncid, resp_varid, 'VAR_SIZE', sprintf('%d;%d', length(time_seconds), length(wnum)));
            netcdf.putAtt(ncid, resp_varid, 'VAR_DEPEND', 'DATETIME;WAVENUMBER');
            netcdf.putAtt(ncid, resp_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, resp_varid, 'VAR_UNITS', 'mW-1 m2 sr cm');
            netcdf.putAtt(ncid, resp_varid, 'VAR_SI_CONVERSION', '0.0;10.0;s3 m sr kg-1');
            netcdf.putAtt(ncid, resp_varid, 'VAR_VALID_MIN', single(0.0));
            netcdf.putAtt(ncid, resp_varid, 'VAR_VALID_MAX', single(10000.0));
            netcdf.putAtt(ncid, resp_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % RADIANCE_CALIBRATION.UNCERTAINTY
            netcdf.putAtt(ncid, calerror_varid, 'VAR_NAME', 'RADIANCE_CALIBRATION.UNCERTAINTY');
            netcdf.putAtt(ncid, calerror_varid, 'VAR_DESCRIPTION', 'Absolute calibration error 1-sigma absolute calibration error for the radiance. Calculated based on ambient blackbody apex temperature.');
            netcdf.putAtt(ncid, calerror_varid, 'VAR_NOTES', '1-sigma absolute calibration error for the radiance. Calculated based on ambient blackbody apex temperature.');
            netcdf.putAtt(ncid, calerror_varid, 'VAR_SIZE', sprintf('%d;%d', length(time_seconds), length(wnum)));
            netcdf.putAtt(ncid, calerror_varid, 'VAR_DEPEND', 'DATETIME;WAVENUMBER');
            netcdf.putAtt(ncid, calerror_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, calerror_varid, 'VAR_UNITS', 'mW m-2 sr-1 cm-1');
            netcdf.putAtt(ncid, calerror_varid, 'VAR_SI_CONVERSION', '0.0;0.1;kg m-1 sr-1 s-3');
            netcdf.putAtt(ncid, calerror_varid, 'VAR_VALID_MIN', single(0.0));
            netcdf.putAtt(ncid, calerror_varid, 'VAR_VALID_MAX', single(1000.0));
            netcdf.putAtt(ncid, calerror_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % RADIANCE_FOV
            netcdf.putAtt(ncid, fov_varid, 'VAR_NAME', 'RADIANCE_FOV');
            netcdf.putAtt(ncid, fov_varid, 'VAR_DESCRIPTION', 'Measurement field-of-view');
            netcdf.putAtt(ncid, fov_varid, 'VAR_NOTES', 'Full-angle zenith FOV = 2 x FFOVhalfAngle from the AERI summary file.');
            netcdf.putAtt(ncid, fov_varid, 'VAR_SIZE', '1');
            netcdf.putAtt(ncid, fov_varid, 'VAR_DEPEND', 'CONSTANT');
            netcdf.putAtt(ncid, fov_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, fov_varid, 'VAR_UNITS', 'mrad');
            netcdf.putAtt(ncid, fov_varid, 'VAR_SI_CONVERSION', '0.0;1.0E-3;rad');
            netcdf.putAtt(ncid, fov_varid, 'VAR_VALID_MIN', single(0.0));
            netcdf.putAtt(ncid, fov_varid, 'VAR_VALID_MAX', single(100.0));
            netcdf.putAtt(ncid, fov_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % FLAG.MEASUREMENT.QUALITY
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_NAME', 'FLAG.MEASUREMENT.QUALITY');
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_DESCRIPTION', 'Quality control bitmask flag');
            if have_qc
                netcdf.putAtt(ncid, flag_details_varid, 'VAR_NOTES', '0 = passed, 1 = failed for each test. Use flag_masks and flag_meanings to identify individual tests; user chooses which flags to apply.');
            else
                netcdf.putAtt(ncid, flag_details_varid, 'VAR_NOTES', 'Quality control not available for this day (AERI Armory quality_control failed); all values set to the fill value.');
            end
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_DEPEND', 'DATETIME');
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_DATA_TYPE', 'INTEGER');
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_UNITS', '1');
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_SI_CONVERSION', '0;1;1');
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_VALID_MIN', int32(0));
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_VALID_MAX', int32(sum(flag_masks)));
            netcdf.putAtt(ncid, flag_details_varid, 'VAR_FILL_VALUE', int32(-1));
            netcdf.putAtt(ncid, flag_details_varid, 'flag_masks', flag_masks);
            netcdf.putAtt(ncid, flag_details_varid, 'flag_meanings', strjoin(flag_names, ' '));

            % PATH.DIFFERENCE_MAXIMUM
            netcdf.putAtt(ncid, mopd_varid, 'VAR_NAME', 'PATH.DIFFERENCE_MAXIMUM');
            netcdf.putAtt(ncid, mopd_varid, 'VAR_DESCRIPTION', 'Maximum optical path difference');
            netcdf.putAtt(ncid, mopd_varid, 'VAR_NOTES', 'Full Width Half Maximum = 1.2067/(2*Maximum Optical Path Difference). AERI Ideal Line Shape available upon request.');
            netcdf.putAtt(ncid, mopd_varid, 'VAR_SIZE', '1');
            netcdf.putAtt(ncid, mopd_varid, 'VAR_DEPEND', 'CONSTANT');
            netcdf.putAtt(ncid, mopd_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, mopd_varid, 'VAR_UNITS', 'cm');
            netcdf.putAtt(ncid, mopd_varid, 'VAR_SI_CONVERSION', '0.0;0.01;m');
            netcdf.putAtt(ncid, mopd_varid, 'VAR_VALID_MIN', single(0.0));
            netcdf.putAtt(ncid, mopd_varid, 'VAR_VALID_MAX', single(10.0));
            netcdf.putAtt(ncid, mopd_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % SURFACE.TEMPERATURE
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_NAME', 'SURFACE.TEMPERATURE');
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_DESCRIPTION', 'Surface temperature');
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_NOTES', 'From outsideAirTemp, hatch opening, not a dedicated 2 m surface station. See SURFACE.TEMPERATURE_SOURCE.');
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_DEPEND', 'DATETIME');
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_UNITS', 'K');
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_SI_CONVERSION', '0.0;1.0;K');
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_VALID_MIN', single(173.0));
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_VALID_MAX', single(333.0));
            netcdf.putAtt(ncid, surftemp_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % SURFACE.TEMPERATURE_SOURCE
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_NAME', 'SURFACE.TEMPERATURE_SOURCE');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_DESCRIPTION', 'Source of temperature measurement');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_NOTES', ' ');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_SIZE', '1');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_DEPEND', 'CONSTANT');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_DATA_TYPE', 'STRING');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_UNITS', ' ');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_SI_CONVERSION', ' ');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_VALID_MIN', ' ');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_VALID_MAX', ' ');
            netcdf.putAtt(ncid, surftemp_src_varid, 'VAR_FILL_VALUE', ' ');

            % SURFACE.PRESSURE
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_NAME', 'SURFACE.PRESSURE');
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_DESCRIPTION', 'Surface pressure');
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_NOTES', 'From atmosphericPressure, sensor housed in the AERI electronics enclosure. See SURFACE.PRESSURE_SOURCE.');
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_DEPEND', 'DATETIME');
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_DATA_TYPE', 'REAL');
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_UNITS', 'hPa');
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_SI_CONVERSION', '0.0;1.0E2;kg m-1 s-2');
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_VALID_MIN', single(500.0));
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_VALID_MAX', single(1100.0));
            netcdf.putAtt(ncid, surfpres_varid, 'VAR_FILL_VALUE', single(-9999.0));

            % SURFACE.PRESSURE_SOURCE
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_NAME', 'SURFACE.PRESSURE_SOURCE');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_DESCRIPTION', 'Source of pressure measurement');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_NOTES', ' ');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_SIZE', '1');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_DEPEND', 'CONSTANT');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_DATA_TYPE', 'STRING');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_UNITS', ' ');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_SI_CONVERSION', ' ');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_VALID_MIN', ' ');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_VALID_MAX', ' ');
            netcdf.putAtt(ncid, surfpres_src_varid, 'VAR_FILL_VALUE', ' ');

            if debugTemp
                % airNearInterferometerTemp
                netcdf.putAtt(ncid, airtemp_varid, 'VAR_NAME', 'airNearInterferometerTemp');
                netcdf.putAtt(ncid, airtemp_varid, 'VAR_DESCRIPTION', 'Ambient air temperature near the interferometer');
                netcdf.putAtt(ncid, airtemp_varid, 'VAR_NOTES', ' ');
                netcdf.putAtt(ncid, airtemp_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
                netcdf.putAtt(ncid, airtemp_varid, 'VAR_DEPEND', 'DATETIME');
                netcdf.putAtt(ncid, airtemp_varid, 'VAR_DATA_TYPE', 'REAL');
                netcdf.putAtt(ncid, airtemp_varid, 'VAR_UNITS', 'degrees_Kelvin');
                
                % interferometerWindowTemp
                netcdf.putAtt(ncid, windowtemp_varid, 'VAR_NAME', 'interferometerWindowTemp');
                netcdf.putAtt(ncid, windowtemp_varid, 'VAR_DESCRIPTION', 'Interferometer window temperature measured on the outside of the aluminum window flange');
                netcdf.putAtt(ncid, windowtemp_varid, 'VAR_NOTES', ' ');
                netcdf.putAtt(ncid, windowtemp_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
                netcdf.putAtt(ncid, windowtemp_varid, 'VAR_DEPEND', 'DATETIME');
                netcdf.putAtt(ncid, windowtemp_varid, 'VAR_DATA_TYPE', 'REAL');
                netcdf.putAtt(ncid, windowtemp_varid, 'VAR_UNITS', 'degrees_Kelvin');

                % SCEtemp
                netcdf.putAtt(ncid, scetemp_varid, 'VAR_NAME', 'SCEtemp');
                netcdf.putAtt(ncid, scetemp_varid, 'VAR_DESCRIPTION', 'Signal conditioning electronics inside air temperature');
                netcdf.putAtt(ncid, scetemp_varid, 'VAR_NOTES', ' ');
                netcdf.putAtt(ncid, scetemp_varid, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
                netcdf.putAtt(ncid, scetemp_varid, 'VAR_DEPEND', 'DATETIME');
                netcdf.putAtt(ncid, scetemp_varid, 'VAR_DATA_TYPE', 'REAL');
                netcdf.putAtt(ncid, scetemp_varid, 'VAR_UNITS', 'degrees_Kelvin');
            end

            if doBiasVars
                netcdf.putAtt(ncid, sceneMir_id, 'VAR_NAME', 'sceneMirrorTemp');
                netcdf.putAtt(ncid, sceneMir_id, 'VAR_DESCRIPTION', [srcLongname(sum_file, 'sceneMirrorTemp', 'Scene mirror temperature') ', from SUM file']);
                netcdf.putAtt(ncid, sceneMir_id, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
                netcdf.putAtt(ncid, sceneMir_id, 'VAR_DEPEND', 'DATETIME');
                netcdf.putAtt(ncid, sceneMir_id, 'VAR_DATA_TYPE', 'REAL');
                netcdf.putAtt(ncid, sceneMir_id, 'VAR_UNITS', 'degrees_Kelvin');
                netcdf.putAtt(ncid, encRH_id, 'VAR_NAME', 'interferometerEnclosureRelativeHumidity');
                netcdf.putAtt(ncid, encRH_id, 'VAR_DESCRIPTION', 'Relative humidity in the interferometer enclosure, from SUM file');
                netcdf.putAtt(ncid, encRH_id, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
                netcdf.putAtt(ncid, encRH_id, 'VAR_DEPEND', 'DATETIME');
                netcdf.putAtt(ncid, encRH_id, 'VAR_DATA_TYPE', 'REAL');
                netcdf.putAtt(ncid, encRH_id, 'VAR_UNITS', '%');
                netcdf.putAtt(ncid, coolI_id, 'VAR_NAME', 'coolerCurrent');
                netcdf.putAtt(ncid, coolI_id, 'VAR_DESCRIPTION', 'Stirling cycle cooler current, from SUM file');
                netcdf.putAtt(ncid, coolI_id, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
                netcdf.putAtt(ncid, coolI_id, 'VAR_DEPEND', 'DATETIME');
                netcdf.putAtt(ncid, coolI_id, 'VAR_DATA_TYPE', 'REAL');
                netcdf.putAtt(ncid, coolI_id, 'VAR_UNITS', 'A');
                f1_vars = {bbsup_id, 'BBsupportStructureTemp', 'Blackbody support structure temperature', 'degrees_Kelvin'; ...
                           enc_id, 'sceneMirPosEncoder', 'Scene mirror position encoder value', 'count'; ...
                           bbApex_id, 'ref1BlackbodyApexTemp', 'Reference blackbody 1 apex temperature', 'degrees_Kelvin'; ...
                           bbBot_id, 'ref1BlackbodyBottomRimTemp', 'Reference blackbody 1 bottom rim temperature', 'degrees_Kelvin'};
                for v = 1:size(f1_vars, 1)
                    netcdf.putAtt(ncid, f1_vars{v,1}, 'VAR_NAME', f1_vars{v,2});
                    netcdf.putAtt(ncid, f1_vars{v,1}, 'VAR_DESCRIPTION', [srcLongname(f1_file, f1_vars{v,2}, f1_vars{v,3}) ', from F1 file']);
                    netcdf.putAtt(ncid, f1_vars{v,1}, 'VAR_SIZE', sprintf('%d', length(time_seconds)));
                    netcdf.putAtt(ncid, f1_vars{v,1}, 'VAR_DEPEND', 'DATETIME');
                    netcdf.putAtt(ncid, f1_vars{v,1}, 'VAR_DATA_TYPE', 'REAL');
                    netcdf.putAtt(ncid, f1_vars{v,1}, 'VAR_UNITS', f1_vars{v,4});
                end
                
                for v = 1:length(c1_temp_vars)
                    netcdf.putAtt(ncid, c1_temp_ids(v), 'VAR_NAME', c1_temp_vars{v});
                    netcdf.putAtt(ncid, c1_temp_ids(v), 'VAR_DESCRIPTION', [c1_temp_desc{v} ', from C1 file']);
                    netcdf.putAtt(ncid, c1_temp_ids(v), 'VAR_NOTES', ' ');
                    netcdf.putAtt(ncid, c1_temp_ids(v), 'VAR_SIZE', sprintf('%d', length(time_seconds)));
                    netcdf.putAtt(ncid, c1_temp_ids(v), 'VAR_DEPEND', 'DATETIME');
                    netcdf.putAtt(ncid, c1_temp_ids(v), 'VAR_DATA_TYPE', 'REAL');
                    netcdf.putAtt(ncid, c1_temp_ids(v), 'VAR_UNITS', 'degrees_Kelvin');
                end
            end

            % Global attributes (GEOMS header information)
            if ~is_earthcare
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'Conventions', 'GEOMS-1.0');
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'title', sprintf('AERI %s processed data', location));
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'source', 'AERI instrument');
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'history', sprintf('Created on %s', datestr(now, 'yyyy-mm-dd HH:MM:SS')));
            end
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'PI_NAME', 'Huang;Yi');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'PI_AFFILIATION', 'McGill University;MCGILL');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'PI_ADDRESS', '805 Sherbrooke St W Montreal;QC H3A 0B9;CANADA');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'PI_EMAIL', 'yi.huang@mcgill.ca');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DO_NAME', 'Riot-Bretecher;Benjamin');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DO_AFFILIATION', 'McGill University;MCGILL');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DO_ADDRESS', '805 Sherbrooke St W Montreal;QC H3A 0B9;CANADA');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DO_EMAIL', 'benjamin.riotbretecher@mail.mcgill.ca');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DS_NAME', 'Riot-Bretecher;Benjamin');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DS_AFFILIATION', 'McGill University;MCGILL');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DS_ADDRESS', '805 Sherbrooke St W Montreal;QC H3A 0B9;CANADA');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DS_EMAIL', 'benjamin.riotbretecher@mail.mcgill.ca');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_DESCRIPTION', sprintf('Processed AERI radiance data from %s%s', location, repmat(', channels 1 and 2', 1, withCh2_day)));
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_DISCIPLINE', data_discipline);
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_GROUP', 'EXPERIMENTAL;SCALAR.STATIONARY');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_LOCATION', data_location);
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_SOURCE', data_source);
            var_list = 'DATETIME;INTEGRATION.TIME;LATITUDE.INSTRUMENT;LONGITUDE.INSTRUMENT;ALTITUDE.INSTRUMENT;WAVENUMBER;RADIANCE;RADIANCE_NOISE.EQUIVALENT;RADIANCE_CALIBRATION.UNCERTAINTY;RADIANCE_FOV;RESPONSIVITY_SPECTRAL;FLAG.MEASUREMENT.QUALITY;PATH.DIFFERENCE_MAXIMUM;SURFACE.TEMPERATURE;SURFACE.TEMPERATURE_SOURCE;SURFACE.PRESSURE;SURFACE.PRESSURE_SOURCE';

            if debugTemp
                var_list = [var_list ';airNearInterferometerTemp;interferometerWindowTemp;SCEtemp'];
            end
            if doBiasVars
                var_list = [var_list ';sceneMirrorTemp;interferometerEnclosureRelativeHumidity;coolerCurrent;BBsupportStructureTemp;sceneMirPosEncoder;ref1BlackbodyApexTemp;ref1BlackbodyBottomRimTemp'];
                for v = 1:length(c1_temp_vars)
                    var_list = [var_list ';' c1_temp_vars{v}];
                end
            end
            
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_VARIABLES', var_list);
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_START_DATE', start_datestr_iso);
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_STOP_DATE', stop_datestr_iso);
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_FILE_VERSION', data_file_version);
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_MODIFICATIONS', sprintf('Version %s', data_file_version));
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_CAVEATS', 'Unknown');
            if is_earthcare
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_RULES_OF_USE', 'Follows the EVDC EarthCARE data protocol at https://earthcare-protocol.evdc.nilu.no/');
            else
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_RULES_OF_USE', 'Unknown');
            end
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_ACKNOWLEDGEMENT', ' ');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_QUALITY', 'Quality-controlled using multiple flags from AERI Armory; see FLAG.MEASUREMENT.QUALITY');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_TEMPLATE', 'GEOMS-TE-AERI-001');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'DATA_PROCESSOR', ' ');
            [~, filename_only, ext] = fileparts(nc_output_filename);
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_NAME', [filename_only, ext]);
            file_generation_iso = datestr(datetime('now', 'TimeZone', 'UTC'), 'yyyymmddTHHMMSSZ');
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_GENERATION_DATE', file_generation_iso);
            if is_earthcare
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_ACCESS', 'EARTHCARE');
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_PROJECT_ID', 'AOID39821');
            else
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_ACCESS', 'Benjamin Riot-Bretêcher;');
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_PROJECT_ID', 'Unknown');
            end
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_DOI', ' ');
            if is_earthcare
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_ASSOCIATION', 'EARTHCARE');
                string_meta_version = '04R117;CUSTOM';
            else
                netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_ASSOCIATION', 'Benjamin Riot-Bretêcher;');
                string_meta_version = strcat('04R',data_file_version, ';IDLCR8HDF');
            end
            netcdf.putAtt(ncid, netcdf.getConstant('NC_GLOBAL'), 'FILE_META_VERSION', string_meta_version);

            % End define mode before writing data
            netcdf.endDef(ncid);

            % Write data
            time_mjd2k = posix_to_mjd2k(time_seconds);
            lat_series = repmat(lat, length(time_seconds), 1);
            lon_series = repmat(lon, length(time_seconds), 1);
            alt_series = repmat(altitude, length(time_seconds), 1);

            netcdf.putVar(ncid, time_varid, time_mjd2k);
            netcdf.putVar(ncid, integtime_varid, single(sceneViewDuration));
            netcdf.putVar(ncid, lat_varid, single(lat_series));
            netcdf.putVar(ncid, lon_varid, single(lon_series));
            netcdf.putVar(ncid, alt_varid, single(alt_series));
            netcdf.putVar(ncid, wnum_varid, single(wnum));
            netcdf.putVar(ncid, rad_varid, single(rad));
            netcdf.putVar(ncid, skynen_varid, single(skyNENch1_interp));
            netcdf.putVar(ncid, resp_varid, single(respSpecAVGch1_interp));
            netcdf.putVar(ncid, calerror_varid, single(absoluteCalError));
            netcdf.putVar(ncid, fov_varid, single(radiance_fov_mrad));
            netcdf.putVar(ncid, flag_details_varid, int32(flag_bitmask));
            netcdf.putVar(ncid, mopd_varid, single(MOPD));
            netcdf.putVar(ncid, surftemp_varid, single(outsideAirTemp));
            netcdf.putVar(ncid, surftemp_src_varid, surftemp_source_str);
            netcdf.putVar(ncid, surfpres_varid, single(atmosphericPressure));
            netcdf.putVar(ncid, surfpres_src_varid, surfpres_source_str);

            if debugTemp
                netcdf.putVar(ncid, airtemp_varid, single(airNearInterferometerTemp));
                netcdf.putVar(ncid, windowtemp_varid, single(interferometerWindowTemp));
                netcdf.putVar(ncid, scetemp_varid, single(SCEtemp));
            end
            
            if doBiasVars
                netcdf.putVar(ncid, sceneMir_id, single(sceneMirror_aligned));
                netcdf.putVar(ncid, encRH_id, single(enclosureRH_aligned));
                netcdf.putVar(ncid, coolI_id, single(coolerCurrent_aligned));
                netcdf.putVar(ncid, bbsup_id, single(BBsupport_aligned));
                netcdf.putVar(ncid, enc_id, single(encoder_aligned));
                netcdf.putVar(ncid, bbApex_id, single(apex_aligned));
                netcdf.putVar(ncid, bbBot_id, single(botrim_aligned));
                
                for v = 1:length(c1_temp_vars)
                    netcdf.putVar(ncid, c1_temp_ids(v), single(bias_temps.(c1_temp_vars{v})));
                end
            end

            % Close the file
            netcdf.close(ncid);

            fprintf('Daily AERI data saved to GEOMS-compliant netCDF: %s\n', nc_output_filename);
        end

    catch ME
        warning('Error processing AERI file %s: %s\nStack trace:\n%s', ...
            aeri_files(i).name, ME.message, getReport(ME));
    end
end

% Calculate overall flag percentages
for k = 1:length(flag_names)
    if isfield(overall_flag_counts, flag_names{k})
        overall_flag_percentages.(flag_names{k}) = ...
            (overall_flag_counts.(flag_names{k}) / total_observations) * 100;
    end
end

end
function serial = instrumentSerial(day_dir)
% AERI serial number of the unit that took the data in day_dir.
% 1) inst.id ("AERI-125"), copied from the raw archive (cal/inst.id, or the inst.id section of YYMMDD.PAR)
% 2) the data folder, one per unit: aeri_gault = 125, aeri_burnside = 124, aeri_mobile = 122
% Returns '' if neither is found.
serial = '';
id_files = [dir(fullfile(day_dir, '**', 'inst.id')); dir(fullfile(day_dir, '**', '*.PAR'))];
for k = 1:numel(id_files)
    tok = regexp(fileread(fullfile(id_files(k).folder, id_files(k).name)), 'AERI-(\d+)', 'tokens', 'once');
    if ~isempty(tok)
        serial = tok{1};
        return;
    end
end
units = {'aeri_gault', '125'; 'aeri_burnside', '124'; 'aeri_mobile', '122'};
for k = 1:size(units, 1)
    if contains(lower(day_dir), units{k, 1})
        serial = units{k, 2};
        return;
    end
end
end

function ln = srcLongname(file, var, fallback)
% long name of a variable in an AERI netCDF file (attribute "longname"), or fallback
ln = fallback;
if isempty(file), return; end
try
    ln = char(ncreadatt(file, var, 'longname'));
catch
end
end
