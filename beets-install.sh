PLUGINS="convert duplicates fetchart lastgenre lyrics mbsync missing musicbrainz parentwork"
# Check out replay gain plugin https://beets.readthedocs.io/en/stable/plugins/replaygain.html
# Check out fingerprinting https://beets.readthedocs.io/en/stable/plugins/chroma.html
# Check out Thumbnails


pipx install beets
pipx install --force "beets[${PLUGINS// /,}]"
pipx upgrade beets
pipx upgrade "beets[${PLUGINS// /,}]"

#if [[ ! -f "$HOME/.config/beets/config.yaml" ]]; then
    echo "plugins: " >$HOME/.config/beets/config.yaml
#fi
#sed -iE $HOME/.config/beets/config.yaml \
#    -e "/^plugins:/s#^.*#plugins: ${PLUGINS}"

plugins:
$(for p in $PLUGINS; do echo "    - $p"; done)


cat >~/.config/beets/config.yaml <<EOF
directory: ~/CDs/beets-media
library: ~/CDs/beets/musiclibrary.db

plugins:
    - fetchart
    - convert
    - duplicates
    - lastgenre
    - lyrics
    - mbsync
    - missing
    - musicbrainz
    - parentwork

fetchart:
    # auto: yes

    # Pick only trusted album art. Ignore filenames that do not contain one of the keywords in cover_names.
    # cautious: no

    # Prioritize images containing words in this list.
    # cover_names: cover front art album folder.

    # Path to a fallback album art file if no album art was found otherwise. None means disabled.
    # fallback: None

    # Only images with a width bigger or equal to minwidth are considered as valid album art candidates. Default: 0.
    # minwidth: 0
    minwidth: 0

    # A maximum image width to downscale fetched images if they are too big.
    # The resize operation reduces image width to at most maxwidth pixels.
    # The height is recomputed so that the aspect ratio is preserved.
    # See the section on Cover Art Archive Pre-sized Thumbnails below for additional information
    # regarding the Cover Art Archive source.
    # maxwidth: 0

    # The JPEG quality level to use when compressing images (when maxwidth is set). This should be either a number from 1 to 100 or 0 to use the default quality. 65–75 is usually a good starting point. The default behavior depends on the imaging tool used for scaling: ImageMagick tries to estimate the input image quality and uses 92 if it cannot be determined, and PIL defaults to 75.
    # quality: 0

    # The maximum size of a target piece of cover art in bytes. When using an ImageMagick backend this sets -define jpeg:extent=max_filesize. Using PIL this will reduce JPG quality by up to 50% to attempt to reach the target filesize. Neither method is guaranteed to reach the target size, however in most cases it should succeed. Default: 0 (disabled)
    # max_filesize: 0

    # Only images with a width:height ratio of 1:1 are considered as valid album art candidates if set to yes. It is also possible to specify a certain deviation to the exact ratio to still be considered valid. This can be done either in pixels (enforce_ratio: 10px) or as a percentage of the longer edge (enforce_ratio: 0.5%). Default: no.
    # enforce_ratio: no

    # List of sources to search for images. An asterisk * expands to all available sources. Default: filesystem coverart itunes amazon albumart, i.e., everything but wikipedia, google, fanarttv and lastfm. Enable those sources for more matches at the cost of some speed. They are searched in the given order, thus in the default config, no remote (Web) art source are queried if local art is found in the filesystem. To use a local image as fallback, move it to the end of the list. For even more fine-grained control over the search order, see the section on Album Art Sources below.
    # sources: List of sources to search for images. An asterisk * expands to all available sources.
    # Default: filesystem coverart itunes amazon albumart, i.e., everything but wikipedia, google, fanarttv and lastfm.
    # Enable those sources for more matches at the cost of some speed. They are searched in the given order,
    # thus in the default config, no remote (Web) art source are queried if local art is found in the filesystem.
    # To use a local image as fallback, move it to the end of the list.
    # For even more fine-grained control over the search order, see the section on Album Art Sources below.
    # sources: filesystem coverart itunes amazon albumart
    # sources: filesystem coverart itunes amazon albumart wikipedia

    # google_key: Your Google API key (to enable the Google Custom Search backend). Default: None.

    # The custom search engine to use.
    # google_engine: The beets custom search engine, which searches the entire web.

    # fanarttv_key: The personal API key for requesting art from fanart.tv. See below.

    # lastfm_key: The personal API key for requesting art from Last.fm. See below.

    # If enabled, fetchart stores the artwork’s source in a flexible tag named art_source.
    # See below for the rationale behind this.
    # store_source: no.

    # If enabled, fetchart retrieves artwork in the highest resolution it can find
    # (warning: image files can sometimes reach >20MB).
    # high_resolution: no

    # If enabled, Pillow or ImageMagick backends are instructed to store cover art as non-progressive JPEG.
    # You might need this if you use DAPs that don’t support progressive images.
    # deinterlace: no

    # If enabled, forced the cover image into the specified format.
    # Most often, this will be either JPEG, PNG, or WEBP (see image-formats).
    # Also respects deinterlace. Default: None (leave unchanged).
    # cover_format: 

    # Note: maxwidth and enforce_ratio options require either ImageMagick or Pillow.

import:
    incremental: yes
    copy: no
    quiet: yes
    log: ~/CDs/beets/import.log

lastgenre:

    # Fetch genres automatically during import.
    # auto: yes

    # Use a canonicalization tree. Setting this to yes will use a built-in tree.
    # You can also set it to a path, like the whitelist config value, to use your own tree.
    # canonical: no
    canonical: yes

    # This option only takes effect with force: no, Setting this to yes will result in cleanup of existing genres.
    # That includes canonicalization and whitelisting, if enabled.
    # If no matching genre can be determined, the fallback is used instead.
    # cleanup_existing: no

    # Number of genres to fetch.
    # count: 1

    # A string to use as a fallback genre when no genre is found or the original genre is not desired to be kept (keep_existing: no). You can use the empty string '' to reset the genre.
    fallback: None

    # force: By default, lastgenre will fetch new genres for empty tags only, enable this option to always try to fetch new last.fm genres. Enable the keep_existing option to combine existing and new genres. (see Handling pre-populated tags). Default: no.

    # keep_existing: This option alters the force behavior. If both force and keep_existing are enabled, existing genres are combined with new ones. Depending on the whitelist setting, existing and new genres are filtered accordingly. To ensure only fresh last.fm genres, disable this option. (see Handling pre-populated tags) Default: no.

    # min_weight: Minimum popularity factor below which genres are discarded. Default: 10.

    # prefer_specific: Sort genres by the most to least specific, rather than most to least popular. Note that this option requires a canonical tree, and if not configured it will automatically enable and use the built-in tree. Default: no.

    # Which entity to look up in Last.fm. Can be either artist, album or track. Default: album.
    # source: album
    source: track

    # whitelist: The filename of a custom genre list, yes to use the internal whitelist, or no to consider all genres valid. Default: yes.

    # title_case: Convert the new tags to TitleCase before saving. Default: yes.

    # ignorelist: A mapping of artist names (or the global '*' key) to lists of genres to exclude. See Genre Ignorelist for more details. Default: no.

missing:

    # Print a count of missing tracks per album, with the global format_album used for formatting.
    # count: no
    count: yes

    # Print a single count of missing tracks in all albums.
    # total: no
    total: yes

duplicates:

    # album: List duplicate albums instead of tracks. Default: no.

    # Use an arbitrary command to compute a checksum of items. This overrides the keys option the first time it is run; however, because it caches the resulting checksum as flexattrs in the database, you can use --key=name_of_the_checksumming_program --key=any_other_keys (or set the keys configuration option) the second time around. Default: ffmpeg -i {file} -f crc -.
    # checksum: ffmpeg -i {file} -f crc -

    # copy: A destination base directory into which to copy matched items. Default: none (disabled).

    # Print a count of duplicate tracks or albums in the format  -  - :  (for tracks) or  - :  (for albums). Default: no.
    # count: no
    count: yes

    # delete: Remove matched items from the library and from the disk. Default: no

    # format: A specific format with which to print every track or album. This uses the same template syntax as beets’ path formats. The usage is inspired by, and therefore similar to, the list command. Default: format_item

    # List every track or album that has duplicates, not just the duplicates themselves. Default: no
    # full: no
    full: yes

    # keys: Define in which track or album fields duplicates are to be searched. By default, the plugin uses the musicbrainz track and album IDs for this purpose. Using the keys option (as a YAML list in the configuration file, or as space-delimited strings in the command-line), you can extend this behavior to consider other attributes.
    # keys: [mb_trackid, mb_albumid]

    # merge: Merge duplicate items by consolidating tracks and-or metadata where possible.

    # move: A destination base directory into which it will move matched items. Default: none (disabled).

    # path: Output the path instead of metadata when listing duplicates. Default: no.

    # strict: Do not report duplicate matches if some of the attributes are not defined (ie. null or empty). Default: no

    # tag: A key=value pair. The plugin will add a new key attribute with value value as a flexattr to the database for duplicate items. Default: no.

    # tiebreak: Dictionary of lists of attributes keyed by items or albums to use when choosing duplicates. By default, the tie-breaking procedure favors the most complete metadata attribute set. If you would like to consider the lower bitrates as duplicates, for example, set tiebreak: items: [bitrate]. Default: {}.

    # remove: Remove matched items from the library, but not from the disk. Default: no.

lyrics:
    # Fetch lyrics automatically during import.
    # auto: yes
    auto: yes

    # A beets query string of items to skip when fetching lyrics during auto import. For example, to skip tracks from Bandcamp or with a Techno genre:
    #   lyrics:
    #     auto_ignore: |
    #       data_source:bandcamp
    #       ,
    #       genres:techno
    #
    # Default: null (nothing is ignored). See Queries for the query syntax.
    # auto_ignore: null

    # translate:
    #     api_key: Api key to access your Azure Translator resource. (see Activate On-the-Fly Translation)
    #     from_languages: By default all lyrics with a language other than translate_to are translated. Use a list of language codes to restrict them.
    #     to_language: Language code to translate lyrics to.
    # translate:
    #     api_key:
    #     from_languages: []
    #     to_language:

    # The maximum distance between the artist and title combination of the music file and lyrics candidate to consider them a match. Lower values will make the plugin more strict, higher values will make it more lenient. This does not apply to the lrclib backend as it matches durations.
    # dist_thresh: 0.11

    # By default, the file will be left unchanged when no lyrics are found. Use the empty string '' to reset the lyrics in such a case.
    # fallback: null

    # By default, beets won’t fetch lyrics if the files already have ones. To instead always fetch lyrics, set the force option to yes.
    # force: no

    # When enabled, tracks that already have synced lyrics are skipped even when force is set. Useful when re-fetching lyrics for a library that contains a mix of synced and plain lyrics and you only want to fill in the gaps. Default: no.
    # keep_synced: no

    # google_API_key: Your Google API key (to enable the Google Custom Search backend).
    # google_API_key: null

    # google_engine_ID: The custom search engine to use. Default: The beets custom search engine, which gathers an updated list of sources known to be scrapeable.
    # google_engine_ID: 009217259823014548361:lndtuqkycfu

    # print: Print lyrics to the console.
    # print: no

    # List of sources to search for lyrics. An asterisk * expands to all available sources. The google source will be automatically deactivated if no google_API_key is setup. By default, musixmatch and tekstowo are excluded because they block the beets User-Agent.
    # sources: [lrclib, google, genius]

    # Prefer synced lyrics over plain lyrics if a source offers them.
    # Currently lrclib is the only source that provides them.
    # Using this option, existing synced lyrics are not replaced by newly fetched plain lyrics
    # (even when force is enabled). To allow that replacement, disable synced.
    # synced: no

# convert:

    # auto: Import transcoded versions of your files automatically during imports. With this option enabled, the importer will transcode all (in the default configuration) non-MP3 files over the maximum bitrate before adding them to your library. Default: no.
    # auto: no

    # Convert your files automatically on import to dest but import the non transcoded version. It uses the default format you have defined in your config file. Default: no.
    # auto_keep: no

    # You probably want to use only one of the auto and auto_keep options, not both. Enabling both will convert your files twice on import, which you probably don’t want.

    # tmpdir: The directory where temporary files will be stored during import. Default: none (system default),

    # copy_album_art: Copy album art when copying or transcoding albums matched using the -a option. Default: no.

    # album_art_maxwidth: Downscale album art if it’s too big. The resize operation reduces image width to at most maxwidth pixels while preserving the aspect ratio. The specified image size will apply to both embedded album art and external image files.

    # dest: The directory where the files will be converted (or copied) to. Default: none.

    # embed: Embed album art in converted items. Default: yes.

    # id3v23: Can be used to override the global id3v23 option. Default: inherit.

    # write_metadata: Can be used to disable writing metadata to converted files. Default: true.

    # max_bitrate: By default, the plugin does not transcode files that are already in the destination format. This option instead also transcodes files with high bitrates, even if they are already in the same format as the output. Note that this does not guarantee that all converted files will have a lower bitrate—that depends on the encoder and its configuration. Default: none. This option will be overridden by the --force flag

    # no_convert: Does not transcode items matching the query string provided (see Queries). For example, to not convert AAC or WMA formats, you can use format:AAC, format:WMA or path::\.(m4a|wma)$. If you only want to transcode WMA format, you can use a negative query, e.g., ^path::\.(wma)$, to not convert any other format except WMA. This option will be overridden by the --force flag

    # never_convert_lossy_files: Cross-conversions between lossy codecs—such as mp3, ogg vorbis, etc.—makes little sense as they will decrease quality even further. If set to yes, lossy files are always copied. Default: no. When never_convert_lossy_files is enabled, lossy source files (for example MP3 or Ogg Vorbis) are normally not transcoded and are instead copied or linked as-is. To explicitly transcode lossy files in spite of this, use the --force option with the convert command (optionally together with --format to choose a target format)

    # paths: The directory structure and naming scheme for the converted files. Uses the same format as the top-level paths section (see Path Format Configuration). Default: Reuse your top-level path format settings.

    # quiet: Prevent the plugin from announcing every file it processes. Default: false.

    # threads: The number of threads to use for parallel encoding. By default, the plugin will detect the number of processors available and use them all.

    # link: By default, files that do not need to be transcoded will be copied to their destination. This option creates symbolic links instead. Note that options such as embed that modify the output files after the transcoding step will cause the original files to be modified as well if link is enabled. For this reason, album-art embedding is disabled for files that are linked. Default: false.

    # hardlink: This options works similar to link, but it creates hard links instead of symlinks. This option overrides link. Only works when converting to a directory on the same filesystem as the library. Default: false.

    # delete_originals: Transcoded files will be copied or moved to their destination, depending on the import configuration. By default, the original files are not modified by the plugin. This option deletes the original files after the transcoding step has completed. Default: false.

    # playlist: The name of a playlist file that should be written on each run of the plugin. A relative file path (e.g playlists/mylist.m3u8) is allowed as well. The final destination of the playlist file will always be relative to the destination path (dest, --dest, -d). This configuration is overridden by the -m (--playlist) command line option. Default: none.

# You can also configure the format to use for transcoding (see the next section):

    # format: The name of the format to transcode to when none is specified on the command line. Default: mp3.

    # formats: A set of formats and associated command lines for transcoding each.
EOF

# vim:ft=bash:foldmethod=marker:commentstring=#%s:foldclose=all:expandtab:sw=4:ts=4:sts=4
