# AERI procedures

![AERI at Inuvik](aeri_125_inuvik.jpg)

This repository contains utilities and pipeline wrappers used to process AERI (Atmospheric Emitted Radiance Interferometer) data. The scripts live under the `aeri/` directory and are intended to be run locally (shell scripts) and from MATLAB. These scripts were made ahead of the PONEX field campaign to facilitate processing and enable quicklooks, but are applicable to all McGill AERI data.

**Please note this repo is experimental, and can contain bugs and/or issues. I would highly appreciate if user can provide feedback to improve the pipeline and make it more user-friendly.**


## Prerequisites

### Docker

The processing scripts rely on a Docker image (AERI Armory) containing the AERI processing tools. You need Docker installed on your system.

#### Installing Docker

**macOS:**
```bash
# Install via Homebrew
brew install --cask docker

# Or download Docker Desktop from:
# https://www.docker.com/products/docker-desktop
```

**Linux:**
```bash
# Ubuntu/Debian
sudo apt-get update
sudo apt-get install docker.io
sudo systemctl start docker
sudo systemctl enable docker

# Add your user to the docker group to run without sudo
sudo usermod -aG docker $USER
# Log out and back in for this to take effect
```

**Windows:**

*Unsupported.* As of right now, the AERI Armory image can only be ran on Linux or MacOS machines.

#### Pulling the AERI Docker Image

The scripts use the image `gitlab.ssec.wisc.edu:5555/aeri/aeri_armory`. Although the scripts should pull it, it is good practice to pull it before running:

```bash
docker pull gitlab.ssec.wisc.edu:5555/aeri/aeri_armory
```

### MATLAB

The GEOMS conversion step requires MATLAB. Ensure MATLAB is installed and accessible from the terminal:

```bash
which matlab
# Should return the path to MATLAB executable
```

## Files of interest

- `aeri/aeri_qc_netcdf.sh` — Run AERI Quality Control (QC) and convert DMV files to netCDF

  - Processes AEYYMMDD folders. If no folder is specified, automatically processes the most recent AE* folder in the input root. Please note the AEYYMMDD folders contained in the /FTP directory are required. To make sure you provide the correct daily folder, ensure the folder contains the YYMMDDC1.RNC file.
  - For each day it runs two steps inside a Docker image:
    1. `quality_control.py` to generate QC output (produces `*QC.nc`).
    2. `dmv_to_netcdf.py` to convert DMV files to `.nc` files.
  - Key options: `-a Process all AE* folders in input directory`,`-i INPUT_ROOT`, `-o OUTPUT_ROOT`, `-f` (force overwrite), `-q` (quiet).
  - Optional positional argument: path to a specific AE folder to process.

- `aeri/aeri_cal_val.sh` — This script run calibration validation procedure (cal_val.py) over day folders. Unless you are intended to verify the calibration, you should not run this component of the pipeline.

  - Processes AEYYMMDD folders. If no folder is specified, automatically processes the most recent AE* folder in the input root.
  - Runs `cal_val.py` inside the Docker image and produces calibration outputs (e.g. files named `bbcal_*`) in each day's `output/` folder.
  - Key options: `-i INPUT_ROOT`, `-o OUTPUT_ROOT`, `-f` (force), `-r "START END"` (record range), `-s` (separate records), `-q` (quiet).
  - Optional positional argument: path to a specific AE folder to process.

- `aeri/run_aeri_pipeline.sh` — Complete pipeline wrapper (recommended)

  - Bash script that runs the full pipeline: QC/netCDF conversion, optional calibration, and GEOMS conversion.
  - Automatically calls `run_aeri_pipeline.m` via MATLAB.
  - Key options: `-i INPUT_ROOT`, `-o OUTPUT_ROOT`, `-c` (include calibration), `-f` (force overwrite), `--no-geoms` (skip GEOMS conversion), `-p` (generate quicklook plots), `-d` (include engineering temperatures, sometimes useful for troubleshooting).

- `aeri/run_aeri_pipeline.m` — MATLAB wrapper

  - Called by `run_aeri_pipeline.sh` or can be used directly in MATLAB.
  - Runs the shell scripts and then calls `processDailyAERIdata_GEOMS.m` for GEOMS conversion.
  - Generates quicklook plots if `doQuicklook` is true. Please beware of file sizes if you run the pipeline for a large dataset.

- `aeri/processDailyAERIdata_GEOMS.m` — GEOMS netCDF conversion

  - Converts AERI netCDF files to GEOMS-compliant format. This file is highly detailed, but has the disadvantage of being heavy.
  - Automatically detects location from lat/lon coordinates in files. If another regular location has to be added, please contact me.
  - Supported locations: Gault, NRC (Ottawa), Burnside, Inuvik, Radar.
  - Optional `debugTemp` flag to include engineering temperatures in the output.

- `aeri/quicklook_timeseries.m` — Time-series quicklook plots

  - Creates time-series plots of radiance in key spectral bands (CO2, O3, Window, H2O).
  - Useful for a quick visualization of the day's data quality and cloud conditions.
  - Inputs: `root_dir`, `output_file` (optional).

- `aeri/quicklook_spectra.m` — Spectra quicklook plots

  - Plots radiance spectra with and without QC filtering for specific times.
  - Inputs: `root_dir`, `time_selections` (cell array), `output_file` (optional), `avg_window_minutes` (optional).

- `aeri/spectral_calibration/` — Spectral calibration after a laser change

  - Jonathan Gero's (UW-SSEC) procedure to get the new `originalLaserWavenumber` of each channel by comparing a clear-sky AERI spectrum with LBLRTM run on a coincident radiosonde. Must be redone every time an AERI laser is replaced.
  - Separate from the processing pipeline, see [Spectral calibration](#spectral-calibration) below.

## Key configuration

- **Docker image**: Scripts use `gitlab.ssec.wisc.edu:5555/aeri/aeri_armory` (configurable via `AERI_IMG` variable).
- **Data structure**: Each day's data should be in a folder named `AEYYMMDD/` (e.g., `AE240408/`). Outputs are written to an `output/` subdirectory under each AE folder.
- **Location detection**: The GEOMS conversion automatically detects instrument location from the latitude/longitude metadata in the netCDF files (tolerance: 0.1°). 

## Usage Examples

### Complete Pipeline 

**Basic usage - process most recent folder:**
```bash
cd aeri/
./run_aeri_pipeline.sh -i ../aeri_proc
```

**Batch processing - all subfolders in provided folder:**
```bash
cd aeri/
./run_aeri_pipeline.sh -i ../aeri_proc -a
```

**With calibration:**
```bash
./run_aeri_pipeline.sh -i ../aeri_proc -c
```

**Force overwrite existing files:**
```bash
./run_aeri_pipeline.sh -i ../aeri_proc -f
```

**With calibration and force overwrite:**
```bash
./run_aeri_pipeline.sh -i ../aeri_proc -c -f
```

**Custom output directory:**
```bash
./run_aeri_pipeline.sh -i ../aeri_proc -o /path/to/output
```

**Generate quicklooks:**
```bash
./run_aeri_pipeline.sh -i ../aeri_proc -p
```

**Include engineering temperatures:**
```bash
./run_aeri_pipeline.sh -i ../aeri_proc -d
```

**Skip GEOMS conversion:**
```bash
./run_aeri_pipeline.sh -i ../aeri_proc --no-geoms
```

### Individual Scripts

**1) QC and netCDF conversion only:**
```bash
cd aeri/
# Process most recent AE folder
./aeri_qc_netcdf.sh -i ../aeri_proc

# Process specific folder
./aeri_qc_netcdf.sh -i ../aeri_proc ../aeri_proc/AE240408

# Force overwrite
./aeri_qc_netcdf.sh -i ../aeri_proc -f
```

**2) Calibration/blackbody processing:**
```bash
# Process most recent AE folder
./aeri_cal_val.sh -i ../aeri_proc

# Process specific folder
./aeri_cal_val.sh -i ../aeri_proc ../aeri_proc/AE240408, false)
% arguments: root_dir, mat (save .mat), nc (save GEOMS netCDF), debugTemp

% Or use the full pipeline wrapper
run_aeri_pipeline('../aeri_proc', '../aeri_proc', false, false, true, false, true, false)
% arguments: inputRoot, outputRoot, doCalVal, force, doGEOMS, processAll, doQuicklook, doDebugTemp
```

**4) Quicklook plots (from MATLAB):**

```matlab
% Time-series quicklook
% Generates a plot of radiance in key bands
quicklook_timeseries('../aeri_proc', 'timeseries.png')

% Spectra quicklook
% Plots spectra at specific times (with optional averaging window)
times = {'2024-04-08 12:00:00', '2024-04-08 18:30:00'};
quicklook_spectra('../aeri_proc', times, 'spectra.png', 30)
% arguments: root_dir, time_selections, output_file, avg_window_minutes
% Saves automatically to output folder with default filename if not specified
quicklook_spectra('../aeri_proc', {'2024-04-08 12:00:00', '2024-04-08 18:30:00'})
quicklook_spectra('../aeri_proc', {'2024-04-08 12:00:00', '2024-04-08 18:30:00'}, 'spectra.png')

% With 10-minute averaging window (averages ±10 min around target times)
quicklook_spectra('../aeri_proc', {'2024-04-08 12:00:00'}, 'spectra_avg.png', 10)

% Multiple times with 5-minute averaging
times = {'2024-04-08 00:00:00', '2024-04-08 06:00:00', '2024-04-08 12:00:00', '2024-04-08 18:00:00'};
quicklook_spectra('../aeri_proc', times, 'spectra_daily.png', 5)
```

**Note on plot outputs:**

- Plots are **always saved** to the output folder
- If you don't provide a filename, default names are used ('timeseries_quicklook.png', 'spectra_quicklook.png')
- If you provide just a filename (e.g., 'plot.png'), it will be saved in the `output/` subfolder of your data directory
- If you provide a full path (e.g., '/path/to/plot.png'), it will be saved there
- QC flags are read directly from the GEOMS files and displayed in the plots

## Expected Output Structure

After processing, each AEYYMMDD folder will contain an `output/` subdirectory with:

```
AE240408/
├── [raw AERI files...]
└── output/
    ├── 20240408QC.nc              # QC output
    ├── 240408B1_cxs.nc            # Converted netCDF files
    ├── 240408B2_cxs.nc
    ├── 240408C1_rnc.nc
    ├── 240408C2_rnc.nc
    ├── 240408_sum.nc
    ├── bbcal_*.png                # Calibration plots (if -c used)
    └── groundbased_aeri_mcgill125_radar_20240408t000000z_20240408t235959z_001.nc  # GEOMS file
```

## Troubleshooting

If a script fails, run it with verbose mode (omit `-q`) to see the docker command and outputs. Check that:

- The Docker image `gitlab.ssec.wisc.edu:5555/aeri/aeri_armory` is accessible
- Volume mounts point to the correct host paths
- Input folders follow the `AEYYMMDD` naming convention
- MATLAB is accessible from the terminal for GEOMS conversion

Common issues:

- **Docker permission errors**: Add your user to the docker group (Linux) or ensure Docker Desktop is running (macOS)
- **MATLAB not found**: Add MATLAB to your PATH or specify the full path in the scripts
- **Location not detected**: Verify lat/lon in netCDF files are correct and within 0.1° of known sites

## Spectral calibration

**Has to be redone every time the laser of an AERI is replaced.** It gives the new `originalLaserWavenumber` for ch1 and ch2 to put in the AERI configuration, by fitting a clear-sky AERI spectrum to an LBLRTM calculation from a radiosonde launched at the same time.

The scripts are Jonathan Gero's (UW-SSEC), with the RNC/SUM conversion done by the AERI Armory and LBLRTM run on Rorqual. Full procedure, inputs and checks: [`aeri/spectral_calibration/README.md`](aeri/spectral_calibration/README.md).

## AERI PC fixes (spurious reboots)

**Run once on each AERI PC (done on Gault and Burnside in Dec 2026, mobile still to do).** Until then the AERIs rebooted (instrument and PC) one to four times a day, with 10 to 25 min gaps each time and sometimes no data until midnight. This was caused by the startup scripts on the PC, not by the instrument. `apply_fixes.sh` runs in Cygwin on the AERI PC. It changes go.sh, ingest_monitor.py, the watchdog, the archive cron job and process_aeri.sh. It lists what it would change and asks before doing anything, and it keeps every original (`_og` files plus `undo.sh`). Details: [`aeri/pc_fixes/README.md`](aeri/pc_fixes/README.md).

## Contact

For questions or issues with these scripts, contact:

**Benjamin Riot-Bretêcher**  
Email: benjamin.riotbretecher@mail.mcgill.ca

## License

This project is licensed under the MIT License - see the `LICENSE` file for details.
