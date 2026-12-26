import 'package:docme_core/docme_core.dart';
import 'package:docme_ui/docme_ui.dart';
import 'package:flutter/cupertino.dart';

import '../../data/backend.dart';
import 'provider_facts.dart';

/// The clinic's first photo, or the initials without one.
class ProviderAvatar extends StatelessWidget {
  const ProviderAvatar({
    super.key,
    required this.provider,
    required this.account,
    this.size = 48,
  });

  final Provider provider;
  final Account account;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initials = InitialsAvatar(
      initials: provider.initials,
      accent: accentFor(provider),
      size: size,
    );
    final photo = provider.photos.firstOrNull;
    if (photo == null) return initials;
    return ClipOval(
      child: _Photo(
        url: account.photoUrl(photo),
        width: size,
        height: size,
        fallback: initials,
      ),
    );
  }
}

/// Every photo of the clinic, side by side.
class ProviderGallery extends StatelessWidget {
  const ProviderGallery({
    super.key,
    required this.provider,
    required this.account,
  });

  static const _height = 150.0;
  static const _width = 200.0;

  final Provider provider;
  final Account account;

  @override
  Widget build(BuildContext context) {
    final photos = provider.photos;
    return SizedBox(
      height: _height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: photos.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) => Semantics(
          image: true,
          label: 'Photo ${i + 1} of ${photos.length}',
          child: ClipRRect(
            borderRadius: const BorderRadius.all(Radius.circular(18)),
            child: _Photo(
              url: account.photoUrl(photos[i]),
              width: _width,
              height: _height,
              fallback: Container(
                width: _width,
                height: _height,
                color: DocMeTokens.of(context).surfaceMuted,
                alignment: Alignment.center,
                child: InitialsAvatar(
                  initials: provider.initials,
                  accent: accentFor(provider),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({
    required this.url,
    required this.width,
    required this.height,
    required this.fallback,
  });

  final String url;
  final double width;
  final double height;

  /// Shown until the photo is there, and when it cannot be loaded.
  final Widget fallback;

  @override
  Widget build(BuildContext context) => Image.network(
    url,
    width: width,
    height: height,
    fit: BoxFit.cover,
    // A photo can be many times larger than this. Half as wide again, so that
    // one in 3:2 still fills a square sharply.
    cacheWidth: (width * 1.5 * MediaQuery.devicePixelRatioOf(context)).round(),
    excludeFromSemantics: true,
    frameBuilder: (_, child, frame, _) => frame == null ? fallback : child,
    errorBuilder: (_, _, _) => fallback,
  );
}
