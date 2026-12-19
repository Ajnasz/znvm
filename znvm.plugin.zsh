_znvm_add_to_path() {
	typeset -Ux PATH path
	path+="$1"
}

_znvm_remove_from_path() {
	typeset -Ux PATH path

	local index=${path[(i)$1]}
	path[$index]=()
}

_znvm_get_install_dir() {
	echo ${ZNVM_DIR:-$HOME/.local/share/znvm}/versions
}

_znvm_get_hook_search_filenames() {
	echo ${ZNVM_SEARCH_FILENAMES:-.znvmrc .nvmrc Dockerfile}
}

__ZNVM_HAS_GNU_LS=""

_znvm_has_gnu_ls() {
	if [ -z "$__ZNVM_HAS_GNU_LS" ]
	then
		ls --color=never /dev/null &>/dev/null
		__ZNVM_HAS_GNU_LS=$?
	fi

	return $__ZNVM_HAS_GNU_LS
}

_znvm_list_installed_versions() {
	if _znvm_has_gnu_ls;then
		ls --color=never -l "$(_znvm_get_install_dir)"
	else
		CLICOLOR=0 ls -l "$(_znvm_get_install_dir)"
	fi
}

_znvm_sort_versions() {
	if sort --version 2>/dev/null | grep -q GNU; then
		sort -V
	else
		if command -v gsort >/dev/null 2>&1; then
			gsort -V
		else
			echo "znvm: GNU sort not found. Install coreutils (e.g. brew install coreutils)" >&2
			return 1
		fi
	fi
}

_znvm_list_remote_versions() {
	curl -s "https://nodejs.org/dist/index.tab" | cut -f 1 | grep -v version | _znvm_sort_versions || return 1
}

_znvm_get_remote_version() {
	local expected_version
	expected_version=$(_znvm_normalize_version "$1")

	local remote_version
	remote_version=$(_znvm_list_remote_versions | awk '/^'"$expected_version"'/ { a=$0 } END { print a }')

	echo "$remote_version"
}

_znvm_get_local_version() {
	local wanted_version
	wanted_version="$1"

	local alias_version
	alias_version=$(_znvm_get_alias_version "$wanted_version")

	local version

	if [ -n "$alias_version" ]
	then
		version="$alias_version"
	else
		version="$wanted_version"
	fi
	version=$(_znvm_normalize_version "${version}")

	local result
	result=$(_znvm_list_installed_versions | awk '/^d/ && $9 ~ /^'"$version"'/ {print $9}' | _znvm_sort_versions) || return 1
	echo $result | tail -1
}

_znvm_get_download_dir() {
	mktemp -d
}

_znvm_get_download_output_path() {
	local download_version
	download_version="$1"

	local tmp_dir
	tmp_dir="$(_znvm_get_download_dir)"

	local output_name
	output_name="node-$download_version.tar.xz"

	local output_path
	output_path="$tmp_dir/$output_name"

	echo "$output_path"
}

_znvm_download_version() {
	local download_version
	download_version="$1"

	local output_path
	output_path="$2"

	local arch
	arch=""

	local os
	os=""

	case "$(uname -m)" in
		"x86_64")
			arch="x64"
			;;
		"armv7l")
			arch="armv7l"
			;;
		"arm64"|"aarch64")
			arch="arm64"
			;;
		*)
			echo "Unsupported architecture: $(uname -m)" >&2
			return 1
			;;
	esac

	case "$(uname -s)" in
		"Linux")
			os="linux"
			;;
		"Darwin")
			os="darwin"
			;;
		*)
			echo "Unsupported operating system: $(uname -s)" >&2
			return 1
			;;
	esac

	local remote_url
	remote_url="https://nodejs.org/dist/$download_version/node-$download_version-$os-$arch.tar.xz"

	if ! curl "$remote_url" --progress-bar -o "$output_path"
	then
		return 1
	fi
}

_znvm_extract() {

	local nodejs_archive_path
	nodejs_archive_path="$1"

	local destination_directory
	destination_directory="$2"

	mkdir -p "$destination_directory"

	tar xJf "$nodejs_archive_path" --strip-components=1 -C "$destination_directory"
}

_znvm_download() {
	local expected_version
	expected_version="$1"

	local download_version
	download_version=$(_znvm_get_remote_version "$expected_version")

	local output_path
	output_path=$(_znvm_get_download_output_path "$download_version")

	if ! _znvm_download_version "$download_version" "$output_path"
	then
		echo "Download failed" >&2
		local output_dir_path
		output_dir_path=$(dirname "$output_path")
		rmdir "$output_dir_path"
		return 1
	fi

	local destination_directory
	destination_directory="$(_znvm_get_install_dir)/$download_version"

	_znvm_extract "$output_path" "$destination_directory"

	if [ -f "$output_path" ]
	then
		rm "$output_path"
	fi

	local output_dir_path
	output_dir_path=$(dirname "$output_path")

	if [ -d "$output_dir_path" ]
	then
		rmdir "$output_dir_path"
	fi
}

_znvm_install() {
	if [ $# -ne 1 ]
	then
		echo "Version is mandantory" >&2
		return 1
	fi

	_znvm_download "$1"

	if [ -z "$(_znvm_get_alias_version default)" ]
	then
		echo "set $DOWNLOAD_VERSION as default" >&2
		_znvm_set_alias_version "default" "$DOWNLOAD_VERSION"
	fi
}

_znvm_copy_packages() {
	if [ $# -lt 1 ] || [ $# -gt 2 ]
	then
		echo "Usage: znvm copy-packages FROM [TO]" >&2
		return 1
	fi

	local from_version to_version
	from_version="$(_znvm_resolve_version "$1")"

	if [ -n "$2" ]
	then
		to_version="$(_znvm_resolve_version "$2")"
	else
		to_version="$(_znvm_extract_version_from_path "$(_znvm_get_version)")"
	fi

	if [ -z "$to_version" ]
	then
		echo "No target version: pass TO or activate a version" >&2
		return 1
	fi

	local from_bin to_bin
	from_bin="$(_znvm_get_install_dir)/$from_version/bin"
	to_bin="$(_znvm_get_install_dir)/$to_version/bin"

	local v
	for v in "$from_version:$from_bin" "$to_version:$to_bin"
	do
		if [ ! -x "${v#*:}/npm" ]
		then
			echo "${v%%:*} not found" >&2
			return 1
		fi
	done

	if [ "$from_version" = "$to_version" ]
	then
		echo "FROM and TO are the same version" >&2
		return 1
	fi

	# the package dir is the path part after node_modules/ (keeps @scope/name)
	local -a packages
	packages=(${(f)"$(PATH="$from_bin:$PATH" npm ls -g --depth=0 --parseable 2>/dev/null \
		| sed -n 's|.*/lib/node_modules/||p' \
		| grep -v -x -e npm -e corepack)"})

	if [ ${#packages} -eq 0 ]
	then
		echo "No global packages in $from_version"
		return 0
	fi

	echo "Installing into $to_version: ${packages[*]}"

	local -a failed copied
	local pkg
	for pkg in $packages
	do
		if PATH="$to_bin:$PATH" npm install -g "$pkg"
		then
			copied+=("$pkg")
		else
			failed+=("$pkg")
		fi
	done

	echo "Summary: ${#copied} copied, ${#failed} failed"
	[ ${#copied} -gt 0 ] && printf '  copied: %s\n' "${copied[@]}"
	[ ${#failed} -gt 0 ] && printf '  failed: %s\n' "${failed[@]}" >&2
	[ ${#failed} -eq 0 ]
}

_znvm_get_version() {
	typeset -Ux PATH path

	local install_dir
	install_dir="$(_znvm_get_install_dir)"

	local match
	match=$path[(r)$install_dir*]

	if [ ! -z "$match" ]
	then
		echo $match
		return 0
	fi

	return 1
}

_znvm_extract_version_from_path() {
	# /home/foo/.znvm/versions/v1.2.3/bin
	local version_path
	version_path="$1"

	# remove the install path
	version_path="${version_path##$(_znvm_get_install_dir)}"
	# remove leading /
	version_path="${version_path#/}"
	# remove every subdirectories of the version string (v1.2.3/bin)
	echo "${version_path%%/*}"
}

_znvm_normalize_version() {
	local version
	version="$1"

	local expected_version
	expected_version="$version"

	if [ -n "${expected_version##v*}" ]
	then
		expected_version="v$expected_version"
	fi

	echo "$expected_version"
}

_znvm_get_version_path() {
	local Version
	version="$1"

	local local_version
	local_version="$(_znvm_get_local_version "$version")"

	echo "$(_znvm_get_install_dir)/$local_version/bin"
}

_znvm_get_alias_version() {
	local alias_version
	alias_version="$1"

	local version
	version=$(_znvm_list_installed_versions | awk '$9 == "'"$alias_version"'" { print $11 }')

	if [ -z "$version" ]
	then
		return 0
	fi

	echo "$version"
	return 0
}

_znvm_list_alias_versions() {
	local version
	version="$1"

	if [ -z "$version" ]
	then
		return 1
	fi

	local alias_version
	_znvm_list_installed_versions | awk '/^l/ && $11 == "'"$version"'" { print $9 }'
}

_znvm_remove_version() {
	local version_to_remove
	version_to_remove="$1"

	local version
	version=$(_znvm_get_local_version "$version_to_remove")

	if [ -z "$version" ]
	then
		echo "No local version found" >&2
		return 1
	fi

	local install_dir
	install_dir="$(_znvm_get_install_dir)"

	if [ -d "$install_dir/$version" ]
	then
		rm -rf "$install_dir/$version"
	fi

	for alias_version in $(_znvm_list_alias_versions "$version")
	do
		echo "Removing alias $alias_version" >&2
		rm -f "$install_dir/$alias_version"

		if [ "$alias_version" = "default" ]
		then
			local versions
			versions="$(_znvm_list_installed_versions | awk '/^d/ {print $9}' | _znvm_sort_versions)" || return 1

			local latest_version
			latest_version="$(echo $versions | tail -n 1)"
			_znvm_set_alias_version "default" "$latest_version"
			echo "Set default to $latest_version" >&2
			znvm use "$latest_version" >&2
		fi
	done
}

_znvm_set_alias_version() {
	local alias_name
	alias_name="$1"

	local version
	version="$2"

	local local_version
	local_version=$(_znvm_get_local_version "$version")

	if [ -z "$local_version" ]
	then
		echo "No local version found" >&2
		return 1
	fi

	local install_dir
	install_dir="$(_znvm_get_install_dir)"

	if [ -L "$install_dir/$alias_name" ]
	then
		rm -f "$install_dir/$alias_name"
	fi

	ln -s "$local_version" "$install_dir/$alias_name"
}

_znvm_find_closest_version() {
	local version
	version="$1"

	local versions
	versions="${2:-$(znvm ls | awk '{ if (NF == 3) { print $3 } else { print $1 } }' | _znvm_sort_versions)}" || return 1

	local existing_versions
	existing_versions="${2:-$(echo $versions | uniq)}"

	local found_version
	found_version=$(echo $existing_versions | awk '/^v?'"$version"'/ { a=$1 } END { print a }')

	if [ -n "$found_version" ]
	then
		echo -n $found_version
		return 0
	fi

	local cut_version
	cut_version=${version%.*}

	if [ "$cut_version" = "$version" ]
	then
		return 1
	fi

	_znvm_find_closest_version "$cut_version" "$existing_versions"
}

_znvm_resolve_version() {
	local wanted_version
	wanted_version="$1"

	local alias_version
	alias_version=$(_znvm_get_alias_version "$wanted_version")

	local resolved_version
	resolved_version="${alias_version:-$wanted_version}"

	# prefix the version with a "v"
	if [ -n "${resolved_version##v*}" ]
	then
		resolved_version="v$resolved_version"
	fi

	local closest_version
	closest_version=$(_znvm_find_closest_version "${resolved_version}")

	local closest_version_warning=0
	if [ -n "$closest_version" ]
	then
		if [ "$resolved_version" != "$closest_version" ]
		then
			closest_version_warning=1
		fi
	fi

	if [ $closest_version_warning -eq 1 ]
	then
		echo "using nodejs version $closest_version for $wanted_version" >&2
	fi

	local version
	version=${closest_version:-$resolved_version}

	echo $version
}

_znvm_use_version() {
	local wanted_version
	wanted_version="$1"

	local version
	version=$(_znvm_resolve_version "$wanted_version")

	local nodejs_path
	nodejs_path=$(_znvm_get_version_path "$version")

	if [ ! -d "$nodejs_path" ]
	then
		echo "$version not found" >&2
		return 1
	fi

	local current_path
	current_path=$(_znvm_get_version)

	if [ "$current_path" = "$nodejs_path" ]
	then
		return 0
	fi

	if [ -n "$current_path" ]
	then
		_znvm_remove_from_path "$current_path"
	fi

	if [ -d "$nodejs_path" ]
	then
		_znvm_add_to_path "$nodejs_path"
	fi

	return 0
}

_znvm_path_to() {
	local wanted_version
	wanted_version="$1"
	if [ -z "$wanted_version" ]
	then
		echo "Version is mandantory" >&2
		return 1
	fi
	local version
	version=$(_znvm_resolve_version "$wanted_version")
	local nodejs_path
	nodejs_path=$(_znvm_get_version_path "$version")
}

_znvm_print_help() {
	echo "$1 install VERSION - Download and install the specified Node.js VERSION."
	echo "$1 use [VERSION] - Switch to a specific Node.js version. If VERSION is omitted, it will load the version specified in $(_znvm_get_hook_search_filenames)."
	echo "$1 deactivate - Remove Node.js from the system PATH, effectively deactivating it."
	echo "$1 activate - Add the default Node.js version to the system PATH, effectively activating it."
	echo "$1 ls - List all installed Node.js versions."
	echo "$1 ls-remote - List all available Node.js versions."
	echo "$1 rm VERSION - Remove the specified Node.js VERSION. Removes all aliases pointing to the version. If the version is the default version, the latest version will be set as the default."
	echo "$1 copy-packages FROM [TO] - Install the global npm packages of version FROM into version TO (default: the active version)."
	echo "$1 which VERSION - Display the version number that would be used if the specified VERSION is not installed."
	echo "$1 alias NAME VERSION - Create an alias NAME for the specified Node.js VERSION."
	echo "$1 current - Display the currently activated Node.js version."
	echo "$1 pathof VERSION - Display the installation path of the specified Node.js VERSION."
	echo "$1 hookwdchange - Automatically load the Node.js version defined in $(_znvm_get_hook_search_filenames) files when changing directories."
}

_znvm_get_version_from_dockerfile() {
	local file_path
	file_path="$1"
	awk '/FROM node:/' $file_path | head -n 1 | cut -d ':' -f 2 | cut -d '.' -f 1 | cut -d '-' -f 1
}

_znvm_get_version_from_rcfile() {
	local file_path
	file_path="$1"
	cat $file_path
}

_znvm_load_conf_of() {
	local file_dir
	file_dir="$1"

	if [ "$file_dir" = "/" ] || [ -z "$file_dir" ]
	then
		return 1
	fi

	local file_names
	file_names="$2"

	local file_name
	local file_path
	for file_name in ${(s( ))file_names}
	do
		file_path="$file_dir/$file_name"

		# check file exists, is regular file and is readable:
		if [ -f "$file_path" ] && [ -r "$file_path" ]
		then
			local node_version;
			node_version=""
			if [ "$file_name" = "Dockerfile" ]
			then
				node_version="$(_znvm_get_version_from_dockerfile $file_path)"
			# if FILE_NAME = *nvmrc, the expression will remove the nvmrc part
			# from the FILE_NAME
			elif [ "${file_name%%nvmrc}" != "$file_name" ]
			then
				node_version="$(_znvm_get_version_from_rcfile $file_path)"
			fi

			if [ -n "$node_version" ]
			then
				znvm use "$node_version"
				return 0
			fi
		fi
	done

	_znvm_load_conf_of "$file_dir:h" "$file_names"
}

_znvm_load_conf() {
	if _znvm_load_conf_of "$PWD" "$(_znvm_get_hook_search_filenames)"
	then
		return 0
	fi

	return 1
}

_znvm_read_nvm_rc_on_pw_change() {
	autoload -U add-zsh-hook

	add-zsh-hook chpwd _znvm_load_conf
}

znvm() {
	if [ $# -lt 1 ]
	then
		_znvm_print_help "$0" >&2
		return 1
	fi

	local command
	command="$1"
	shift

	case "$command" in
		'use')
			if [ $# -eq 1 ]
			then
				_znvm_use_version "$1"
				return $?
			elif [ $# -eq 0 ]
			then
				_znvm_load_conf
				return $?
			else
				_znvm_print_help "$0" >&2
				return 1
			fi
			;;
		'install')
			_znvm_install "$1"
			return $?
			;;
		'copy-packages')
			_znvm_copy_packages "$@"
			return $?
			;;
		'ls')
			_znvm_list_installed_versions | awk 'NF >= 9 {print $9" "$10" "$11}' | _znvm_sort_versions || return 1
			;;
		'ls-remote')
			_znvm_list_remote_versions
			;;
		'which')
			if [ $# -lt 1 ]
			then
				echo "Version is mandantory" >&2
				return 1
			fi
			_znvm_get_local_version "$1"
			return $?
			;;
		'rm')
			_znvm_remove_version "$1"
			return $?
			;;
		'run')
			local version_path
			version_path="$(_znvm_get_version_path)/node"
			$version_path $@
			;;
		'alias')
			_znvm_set_alias_version "$1" "$2"
			return $?
			;;
		'deactivate')
			_znvm_remove_from_path "$(_znvm_get_version)"
			;;
		'activate')
			_znvm_use_version "default"
			return $?
			;;
		'current')
			local current_version
			current_version="$(_znvm_get_version)"
			if [ $? -ne 0 ]
			then
				return 1
			fi
			_znvm_extract_version_from_path "$current_version"
			;;
		'hookwdchange')
			_znvm_read_nvm_rc_on_pw_change
			;;
		'pathof')
			_znvm_get_version_path "$1"
			;;
		'help'|'h')
			_znvm_print_help "$0"
			;;
		*)
			_znvm_print_help "$0" >&2
			return 1
			;;
	esac
}

# vi:ft=zsh:noexpandtab
