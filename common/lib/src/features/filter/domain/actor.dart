part of 'filter.dart';

class FilterActor with Logging, Actor {
  late final _apiLists = Core.get<ListApi>();
  late final _knownFilters = Core.get<KnownFilters>();
  late final _defaultFilters = Core.get<DefaultFilters>();
  late final _selectedFilters = Core.get<SelectedFilters>();
  late final _userConfig = Core.get<CurrentConfig>();

  var _listsToTags = <ListHashId, ListTag>{};
  DateTime lastListsFetch = DateTime(0);

  bool _defaultsApplied = false;
  bool _needsReload = true;

  List<JsonListItem> _lists = [];

  // False for the freemium sample catalog, whose paths are not mirror/v5 and
  // would make every catalog check below warn.
  bool _isRealCatalog = false;

  /// The last catalog request failed and no new one was started. A reload runs
  /// from a config change, so nobody else sees its error and could retry.
  bool get catalogFailed => _catalogFailed;
  bool _catalogFailed = false;

  FilterActor() {
    _userConfig.onChange.listen((_) => reload(Markers.filter));
    _selectedFilters.change(Markers.filter, []);
  }

  /// Fetches the catalog unless a usable one is cached. In v6 the freemium
  /// sample does not count: after an upgrade it would match none of the lists
  /// saved for the device, and [_defaults] would then replace them.
  maybeGetLists(Marker m) async {
    final isSample = !Core.act.isFamily && !_hasRealCatalog(_lists);
    if (_lists.isEmpty || _needsReload || isSample) {
      _catalogFailed = false;
      try {
        _lists = await _apiLists.get(m);
      } catch (_) {
        _catalogFailed = true;
        rethrow;
      }
      _needsReload = false;
    }
  }

  bool _hasRealCatalog(List<JsonListItem> lists) =>
      lists.any((it) => it.path.startsWith("mirror/v5/"));

  Map<ListHashId, ListTag> getListsToTags() => _listsToTags;

  reload(Marker m) async {
    return await log(m).trace("reload", (m) async {
      log(m).i("reloading filter controller");
      await maybeGetLists(m);

      // Prepare a map for quick lookups
      _listsToTags = {};
      for (final list in _lists) {
        _listsToTags[list.id] = "${list.vendor}/${list.variant}";
      }

      // Check every option, not only selected ones: a renamed or removed list
      // turns its option off in _parse, so a check at lookup time never sees it.
      final knownTags = _listsToTags.values.toSet();
      _isRealCatalog = _hasRealCatalog(_lists);
      for (final filter in _isRealCatalog ? _knownFilters.get() : <Filter>[]) {
        for (final option in filter.options) {
          final tags = [
            if (option.action == FilterAction.list) ...option.actionParams,
            if (option.action2 == FilterAction.list) ...option.action2Params!,
          ];
          for (final tag in tags.where((it) => !knownTags.contains(it))) {
            log(m).w("Unknown list tag in filter ${filter.filterName}: $tag");
          }
        }
      }

//    _configs = null;
      _defaultsApplied = false;

      await _parse(m);
    });
  }

  String getFilterContainingList(ListHashId id, {bool full = false}) {
    log(Markers.root).t("getFilterContainingList: $id");

    final list = _lists.firstWhereOrNull((it) => it.id == id);
    if (list == null) {
      if (id.isBlank) return "family stats label none".i18n;
      if (id.length < 16) return "family stats title".i18n; // My exceptions
      return "family stats label none".i18n;
    }

    String? filterName;
    String? optionName;

    outer:
    for (var filter in _knownFilters.get()) {
      for (var option in filter.options) {
        if (option.action == FilterAction.list &&
            option.actionParams.contains("${list.vendor}/${list.variant}")) {
          filterName = filter.filterName;
          optionName = option.optionName;
          break outer;
        }

        // Repeat same thing for the optional second action
        if (option.action2 == FilterAction.list &&
            option.action2Params!.contains("${list.vendor}/${list.variant}")) {
          filterName = filter.filterName;
          optionName = option.optionName;
          break outer;
        }
      }
    }

    filterName = filterDecorDefaults
        .firstWhereOrNull((it) => it.filterName == filterName)
        ?.title;

    if (filterName == null) return "family stats label none".i18n;

    if (full && optionName != null) {
      return "$filterName (${optionName.firstLetterUppercase()})";
    }

    return filterName;
  }

  Future<UserFilterConfig> getConfig(List<FilterSelection> s, Marker m) async {
    final filters = _knownFilters.get();
    await maybeGetLists(m);

    Set<ListHashId> shouldBeLists = {};
    Map<FilterConfigKey, bool> shouldBeConfigs = {};

    for (final selection in s) {
      final filter =
          filters.firstWhere((it) => it.filterName == selection.filterName);

      for (final o in selection.options) {
        final option = filter.options.firstWhere(
          (it) => it.optionName == o,
        );
        log(m).i("getConfig: for option ${option.optionName}");

        if (option.action == FilterAction.list) {
          for (final listTag in option.actionParams) {
            final list = _lists.firstWhereOrNull(
              (it) => "${it.vendor}/${it.variant}" == listTag,
            );

            if (list == null) continue;

            shouldBeLists.add(list.id);
          }
        } else if (option.action == FilterAction.config) {
          final key = FilterConfigKey.values.byName(option.actionParams.first);
          shouldBeConfigs[key] = true;
        }

        // Repeat same thing for the optional second action
        if (option.action2 == FilterAction.list) {
          for (final listTag in option.action2Params!) {
            final list = _lists.firstWhereOrNull(
              (it) => "${it.vendor}/${it.variant}" == listTag,
            );

            if (list == null) continue;

            shouldBeLists.add(list.id);
          }
        } else if (option.action2 == FilterAction.config) {
          final key =
              FilterConfigKey.values.byName(option.action2Params!.first);
          shouldBeConfigs[key] = true;
        }
      }
    }

    log(m).i("getConfig, configs: $shouldBeConfigs");
    return UserFilterConfig(shouldBeLists, shouldBeConfigs);
  }

  _parse(Marker m) async {
    // 1: read filters that we know about (no selections yet)
    final filters = _knownFilters.get();
    await _userConfig.now();
    // Read after the wait: the config may have been dropped meanwhile.
    final userConfig = _userConfig.present;
    if (userConfig == null && !Core.act.isFamily) {
      // The device's lists are not known, so neither is the selection. The
      // defaults must not stand in: they would be saved over those lists.
      await _selectedFilters.change(m, []);
      return;
    }
    final selectedFilters = <FilterSelection>[];

    // 2: map user selected lists to internal tags
    // Tags are "vendor/variant", like "oisd/small"
    List<ListTag> selection = [];
    for (final selectedHashId in userConfig!.lists) {
      final tag = _listsToTags[selectedHashId];
      if (tag == null) {
        if (_isRealCatalog) {
          log(m).w("Selected list not in catalog, ignoring: $selectedHashId");
        }
        continue;
      }

      selection += [tag];
    }

    // 3: find which filters are active based on the tags
    for (final filter in filters) {
      List<OptionName> active = [];
      for (final option in filter.options) {
        if (option.action == FilterAction.list) {
          // For List actions, assume an option is active, if all lists specified
          // for this option are active
          if (option.actionParams.every((it) => selection.contains(it))) {
            active += [option.optionName];
          }
        } else if (option.action == FilterAction.config) {
          // For Config actions, assume an option is active, if the config is set
          final key = FilterConfigKey.values.byName(option.actionParams.first);
          if (userConfig.configs[key] == true) {
            active += [option.optionName];
          }
        }

        // Repeat same thing for the optional second action
        if (option.action2 == FilterAction.list) {
          // For List actions, assume an option is active, if all lists specified
          // for this option are active
          if (option.action2Params!.every((it) => selection.contains(it))) {
            active += [option.optionName];
          }
        } else if (option.action2 == FilterAction.config) {
          // For Config actions, assume an option is active, if the config is set
          final key =
              FilterConfigKey.values.byName(option.action2Params!.first);
          if (userConfig.configs[key] == true) {
            active += [option.optionName];
          }
        }
      }

      selectedFilters
          .add(FilterSelection(filter.filterName, active.distinct().toList()));
    }

    await _selectedFilters.change(m, selectedFilters);
    _reconfigure(m);
  }

  _reconfigure(Marker m) async {
    final filters = _knownFilters.get();
    final selectedFilters = await _selectedFilters.now();
    final userConfig = _userConfig.present;
    if (userConfig == null && !Core.act.isFamily) return; // Dropped, see _parse.

    // 1. figure out how to activate each filter
    Set<ListHashId> shouldBeLists = {};
    Map<FilterConfigKey, bool> shouldBeConfigs = {};

    for (final selection in selectedFilters) {
      final filter =
          filters.firstWhere((it) => it.filterName == selection.filterName);

      // For each filter option, perform the action depending on its type
      for (final o in selection.options) {
        final option = filter.options.firstWhere(
          (it) => it.optionName == o,
        );

        if (option.action == FilterAction.list) {
          // For list action, activate all lists specified by the option

          // Each tag needs to be mapped to ListHashId
          for (final listTag in option.actionParams) {
            final list = _lists.firstWhereOrNull(
              (it) => "${it.vendor}/${it.variant}" == listTag,
            );

            if (list == null) continue;

            shouldBeLists.add(list.id);
          }
        } else if (option.action == FilterAction.config) {
          // For config action, set the config to the value specified by the option
          final key = FilterConfigKey.values.byName(option.actionParams.first);
          shouldBeConfigs[key] = true;
        }

        // Repeat same thing for the optional second action
        if (option.action2 == FilterAction.list) {
          // For list action, activate all lists specified by the option

          // Each tag needs to be mapped to ListHashId
          for (final listTag in option.action2Params!) {
            final list = _lists.firstWhereOrNull(
              (it) => "${it.vendor}/${it.variant}" == listTag,
            );

            if (list == null) continue;

            shouldBeLists.add(list.id);
          }
        } else if (option.action2 == FilterAction.config) {
          // For config action, set the config to the value specified by the option
          final key =
              FilterConfigKey.values.byName(option.action2Params!.first);
          shouldBeConfigs[key] = true;
        }
      }
    }

    // 2. perform the necessary activations
    // List can be empty, that's ok
    final shouldBeConfig = UserFilterConfig(shouldBeLists, shouldBeConfigs);
    if (userConfig != shouldBeConfig) {
      log(m).i("reloading based on userconfig");
      await _userConfig.change(m, shouldBeConfig);
      _needsReload = true;
      return;
    }

    await _defaults(m);
  }

  /// Puts the default lists on when nothing is selected, so v6 never saves
  /// an empty list. In v6 Safe Search alone counts as nothing selected: it
  /// blocks almost nothing (see [v6ListsOn]), and it stays on with the
  /// defaults.
  _defaults(Marker m) async {
    final selectedFilters = await _selectedFilters.now();
    if (_userConfig.present == null && !Core.act.isFamily) return; // Dropped, see _parse.

    // Do nothing if has selections
    final hasSelection = Core.act.isFamily
        ? selectedFilters.any((it) => it.options.isNotEmpty)
        : v6ListsOn(selectedFilters).isNotEmpty;
    if (hasSelection) return;

    // Or if already applied during this runtime
    if (_defaultsApplied) return;

    if (!Core.act.isFamily) {
      log(m).i("Applying defaults");
      var defaults = _defaultFilters.get();
      if (selectedBlocklists(selectedFilters).contains(v6SafeSearch)) {
        defaults = withBlocklist(defaults, v6SafeSearch, true);
      }
      await _selectedFilters.change(m, defaults);
    }

    _defaultsApplied = true;
    await _reconfigure(m);
  }
}
