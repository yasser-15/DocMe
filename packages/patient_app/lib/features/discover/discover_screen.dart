import 'dart:async';

import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../app/not_available.dart';
import '../../app/result_builder.dart';
import '../../data/backend.dart';
import 'provider_card.dart';

/// Search and specialty filters over the providers on the server.
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key, required this.account});

  final Account account;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  static const _all = 'All';

  final _search = TextEditingController();
  Timer? _typing;
  List<Specialty> _specialties = const [];

  /// What the list shows. Follows the search field after a short pause.
  String _query = '';
  Specialty? _specialty;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    widget.account.findLocation(ask: false);
  }

  @override
  void dispose() {
    _typing?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<Result<List<ProviderListing>>> _load() async {
    // Together with the list, so that "Try again" brings both back.
    if (_specialties.isEmpty) {
      final loaded = await widget.account.specialties();
      if (loaded case Ok(:final value) when mounted) {
        setState(() => _specialties = value);
      }
    }
    return widget.account.search(_query, _specialty?.slug);
  }

  void _onTyped(String text) {
    _typing?.cancel();
    _typing = Timer(
      const Duration(milliseconds: 300),
      () => setState(() => _query = text.trim()),
    );
  }

  void _clear() {
    _typing?.cancel();
    setState(() {
      _search.clear();
      _query = '';
      _specialty = null;
    });
  }

  Future<void> _locate() async {
    setState(() => _locating = true);
    final found = await widget.account.findLocation(ask: true);
    if (!mounted) return;
    setState(() => _locating = false);
    if (!found) await showLocationProblem(context);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DocMeTokens.of(context);
    return DocMePage(
      maxWidth: DocMeLayout.maxContentWidth,
      children: [
        CupertinoSearchTextField(
          controller: _search,
          placeholder: 'Doctor, specialty or clinic',
          onChanged: _onTyped,
          onSuffixTap: () {
            _search.clear();
            _onTyped('');
          },
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
          prefixInsets: const EdgeInsetsDirectional.only(start: 16),
          suffixInsets: const EdgeInsetsDirectional.only(end: 16),
          borderRadius: const BorderRadius.all(Radius.circular(24)),
          backgroundColor: tokens.surface,
          itemColor: tokens.inkMuted,
          style: TextStyle(fontSize: 16, color: tokens.ink),
          placeholderStyle: TextStyle(fontSize: 16, color: tokens.inkMuted),
        ),
        const SizedBox(height: 14),
        ChoiceChips(
          options: [_all, for (final s in _specialties) s.name],
          selected: _specialty?.name ?? _all,
          onSelected: (name) => setState(
            () => _specialty = _specialties
                .where((s) => s.name == name)
                .firstOrNull,
          ),
        ),
        ResultBuilder(
          query: (_query, _specialty?.slug),
          load: _load,
          builder: (context, listings) => ValueListenableBuilder(
            valueListenable: widget.account.location,
            builder: (context, location, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SectionHeader(
                  'Providers',
                  trailing: Text(
                    listings.length == 1
                        ? '1 result'
                        : '${listings.length} results',
                  ),
                ),
                if (listings.isEmpty)
                  EmptyState(
                    icon: CupertinoIcons.search,
                    title: 'No matches',
                    message: 'Try a different specialty or clear your search.',
                    action: DocMeButton(label: 'Clear filters', onTap: _clear),
                  )
                else
                  AdaptiveGrid(
                    minItemWidth: 300,
                    children: [
                      for (final listing in listings)
                        ProviderCard(listing: listing, account: widget.account),
                    ],
                  ),
                if (listings.isNotEmpty && location == null) ...[
                  const SizedBox(height: 16),
                  DocMeButton.quiet(
                    context,
                    icon: CupertinoIcons.location_solid,
                    label: _locating ? 'Finding you…' : 'Show distances',
                    onTap: _locating ? null : _locate,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}
