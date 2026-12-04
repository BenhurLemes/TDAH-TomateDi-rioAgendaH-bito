import 'package:material_ui/material_ui.dart';

import '../../data/appearance_repository.dart';
import '../../ui/app_theme.dart';
import '../../ui/widgets.dart';
import 'appearance_controller.dart';

/// Tons de azul prontos: do celeste ao anil, do acinzentado ao vivo. `null`
/// é o azul padrão.
const bluePresets = <(String, AppTint?)>[
  ('Azul', null),
  ('Celeste', AppTint(hue: 197, intensity: 1.05, depth: 1)),
  ('Céu', AppTint(hue: 205, intensity: 1.2, depth: 0.5)),
  ('Aço', AppTint(hue: 208, intensity: 0.55)),
  ('Ardósia', AppTint(hue: 220, intensity: 0.35, depth: -0.4)),
  ('Azul vivo', AppTint(hue: 215, intensity: 1.4, depth: 0.2)),
  ('Cobalto', AppTint(hue: 229, intensity: 1.4, depth: 0.3)),
  ('Marinho', AppTint(hue: 218, intensity: 0.9, depth: -1)),
  ('Índigo', AppTint(hue: 238)),
];

/// Outras cores prontas: tons suaves, todos no mesmo tema escuro.
const colorPresets = <(String, AppTint?)>[
  ('Roxo', AppTint(hue: 268)),
  ('Rosa', AppTint(hue: 330, intensity: 0.85)),
  ('Terracota', AppTint(hue: 14, intensity: 0.85)),
  ('Âmbar', AppTint(hue: 38, intensity: 0.8)),
  ('Oliva', AppTint(hue: 75, intensity: 0.7)),
  ('Verde', AppTint(hue: 145, intensity: 0.8)),
  ('Petróleo', AppTint(hue: 185, intensity: 0.85)),
  ('Grafite', AppTint(hue: 214, intensity: 0.15)),
];

/// Ajustes > Cor do app: escolhe a cor base da interface. Tudo muda na hora;
/// o fundo continua escuro e o texto continua suave em qualquer cor.
class ColorPage extends StatelessWidget {
  const ColorPage({super.key, required this.controller});

  final AppearanceController controller;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cor do app')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) => _Body(controller: controller),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.controller});

  final AppearanceController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final tint = controller.tint;
    final hue = tint?.hue ?? AppPalette.standardHue;
    final intensity = tint?.intensity ?? 1.0;
    final depth = tint?.depth ?? 0.0;
    AppTint tweak({double? h, double? k, double? d}) =>
        AppTint(hue: h ?? hue, intensity: k ?? intensity, depth: d ?? depth);

    return ListView(
      padding: withSystemBottom(
        context,
        const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.xl),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Space.xs,
            vertical: Space.sm,
          ),
          child: Text(
            'Escolha a cor base. O fundo continua escuro e o texto continua '
            'suave, só o tom muda. Fica salvo neste aparelho.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        const SectionLabel('Tons de azul'),
        _Presets(controller: controller, presets: bluePresets),
        const SectionLabel('Outras cores'),
        _Presets(controller: controller, presets: colorPresets),
        const SectionLabel('Personalizar'),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.lg,
              Space.md,
              Space.lg,
              Space.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Tom', style: theme.textTheme.titleSmall),
                const SizedBox(height: Space.sm),
                _HueStrip(intensity: intensity),
                Slider(
                  key: const Key('cor-tom'),
                  value: hue,
                  max: 359,
                  label: 'Tom',
                  onChanged: (v) => controller.preview(tweak(h: v)),
                  onChangeEnd: (v) => controller.choose(tweak(h: v)),
                ),
                Text('Intensidade', style: theme.textTheme.titleSmall),
                Slider(
                  key: const Key('cor-intensidade'),
                  value: intensity.clamp(
                    AppPalette.minIntensity,
                    AppPalette.maxIntensity,
                  ),
                  max: AppPalette.maxIntensity,
                  onChanged: (v) => controller.preview(tweak(k: v)),
                  onChangeEnd: (v) => controller.choose(tweak(k: v)),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final t in ['Cinza', 'Mais cor'])
                      Text(
                        t,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: Space.md),
                Text('Profundidade', style: theme.textTheme.titleSmall),
                Slider(
                  key: const Key('cor-profundidade'),
                  value: depth.clamp(-1.0, 1.0),
                  min: -1,
                  max: 1,
                  onChanged: (v) => controller.preview(tweak(d: v)),
                  onChangeEnd: (v) => controller.choose(tweak(d: v)),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final t in [
                      'Mais fundo (marinho)',
                      'Mais claro (céu)',
                    ])
                      Text(
                        t,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (tint != null) ...[
          const SizedBox(height: Space.md),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.restart_alt),
              label: const Text('Voltar ao azul padrão'),
              onPressed: () => controller.choose(null),
            ),
          ),
        ],
        const SectionLabel('Claridade pelo horário'),
        _DaylightCard(controller: controller),
      ],
    );
  }
}

/// Liga a claridade pelo horário e escolhe o quanto clareia, com uma faixa
/// das 24 horas mostrando como o fundo fica em cada hora.
class _DaylightCard extends StatelessWidget {
  const _DaylightCard({required this.controller});

  final AppearanceController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final day = controller.daylight;
    final percent = (controller.daylightLevel * 100).round();
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            key: const Key('claridade-ligada'),
            value: day.enabled,
            title: const Text('Mais claro de dia, escuro à noite'),
            subtitle: const Text(
              'Segue o relógio do aparelho (e o fuso): clareia aos poucos das '
              '6h às 9h e volta ao escuro das 17h às 20h. O texto continua '
              'claro; de dia o fundo vira um azul médio.',
            ),
            onChanged: (v) => controller.setDaylight(day.copyWith(enabled: v)),
          ),
          if (day.enabled)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Space.lg,
                0,
                Space.lg,
                Space.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Quanto clareia', style: theme.textTheme.titleSmall),
                  Slider(
                    key: const Key('claridade-forca'),
                    value: day.strength,
                    onChanged: (v) =>
                        controller.previewDaylight(day.copyWith(strength: v)),
                    onChangeEnd: (v) =>
                        controller.setDaylight(day.copyWith(strength: v)),
                  ),
                  _DayStrip(controller: controller),
                  const SizedBox(height: Space.sm),
                  Text(
                    percent == 0
                        ? 'Agora: escuro da noite.'
                        : 'Agora: $percent% da claridade máxima.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Faixa das 0h às 24h com a cor de fundo de cada hora e a hora de agora.
class _DayStrip extends StatelessWidget {
  const _DayStrip({required this.controller});

  final AppearanceController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = controller.basePalette;
    final now = controller.now();
    final day = DateTime(now.year, now.month, now.day);
    final nowFraction = (now.hour * 60 + now.minute) / (24 * 60);
    final labels = theme.textTheme.labelSmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Padding(
      // Alinha com a trilha do Slider logo acima.
      padding: const EdgeInsets.symmetric(horizontal: Space.xl),
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, box) => SizedBox(
              height: 24,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(Radii.sm),
                        border: Border.all(color: scheme.outlineVariant),
                        gradient: LinearGradient(
                          colors: [
                            for (var m = 0; m <= 24 * 60; m += 30)
                              base
                                  .withDaylight(
                                    controller.levelAt(
                                      day.add(Duration(minutes: m)),
                                    ),
                                  )
                                  .surface,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: box.maxWidth * nowFraction - 1,
                    top: -3,
                    bottom: -3,
                    child: Container(
                      width: 2,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Space.xs),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final h in ['0h', '6h', '12h', '18h', '24h'])
                Text(h, style: labels),
            ],
          ),
        ],
      ),
    );
  }
}

/// Grade de cores prontas; a escolhida fica marcada.
class _Presets extends StatelessWidget {
  const _Presets({required this.controller, required this.presets});

  final AppearanceController controller;
  final List<(String, AppTint?)> presets;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      children: [
        for (final (name, preset) in presets)
          _Swatch(
            name: name,
            palette: preset == null
                ? AppPalette.standard
                : AppPalette.tinted(
                    hue: preset.hue,
                    intensity: preset.intensity,
                    depth: preset.depth,
                  ),
            selected: preset == controller.tint,
            onTap: () => controller.choose(preset),
          ),
      ],
    );
  }
}

/// Amostra de uma cor pronta: o fundo, um cartão e a cor de destaque.
class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.name,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: Radii.card,
        child: Container(
          width: 96,
          padding: const EdgeInsets.all(Space.sm),
          decoration: BoxDecoration(
            color: palette.background,
            borderRadius: Radii.card,
            border: Border.all(
              color: selected ? scheme.primary : palette.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 36,
                padding: const EdgeInsets.all(Space.sm),
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(Radii.sm),
                ),
                child: Row(
                  children: [
                    CircleAvatar(radius: 8, backgroundColor: palette.primary),
                    const SizedBox(width: Space.xs + 2),
                    Expanded(
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: palette.textMuted,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Space.sm),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: palette.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (selected)
                    Icon(Icons.check, size: 16, color: palette.primary),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Faixa com todos os tons, para guiar o controle "Tom".
class _HueStrip extends StatelessWidget {
  const _HueStrip({required this.intensity});

  final double intensity;

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Alinha com a trilha do Slider logo abaixo.
      padding: const EdgeInsets.symmetric(horizontal: Space.xl),
      child: Container(
        height: 12,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          gradient: LinearGradient(
            colors: [
              for (var h = 0; h <= 360; h += 30)
                AppPalette.tinted(
                  hue: h.toDouble(),
                  intensity: intensity,
                ).primary,
            ],
          ),
        ),
      ),
    );
  }
}
