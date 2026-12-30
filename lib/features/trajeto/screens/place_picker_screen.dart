import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as g;
import 'package:latlong2/latlong.dart';

import '../../../core/config/env.dart';
import '../../../core/theme/theme.dart';
import '../../radar/widgets/map/radar_pin.dart';
import '../models/commute_models.dart';

/// Escolha de Casa ou Trabalho no mapa, com raio.
class PlacePickerScreen extends StatefulWidget {
  const PlacePickerScreen({
    super.key,
    required this.title,
    required this.initial,
    this.startLat = -23.5505,
    this.startLng = -46.6333,
  });

  final String title;
  final SavedPlace? initial;
  final double startLat;
  final double startLng;

  @override
  State<PlacePickerScreen> createState() => _PlacePickerScreenState();
}

class _PlacePickerScreenState extends State<PlacePickerScreen> {
  late double _lat;
  late double _lng;
  late int _radius;

  @override
  void initState() {
    super.initState();
    _lat = widget.initial?.lat ?? widget.startLat;
    _lng = widget.initial?.lng ?? widget.startLng;
    _radius = widget.initial?.radiusM ?? SavedPlace.defaultRadiusM;
  }

  void _move(double lat, double lng) => setState(() {
    _lat = lat;
    _lng = lng;
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              SavedPlace(lat: _lat, lng: _lng, radiusM: _radius),
            ),
            child: Text(
              'Salvar',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Env.hasGoogleMaps
                ? _GooglePick(
                    lat: _lat,
                    lng: _lng,
                    radius: _radius,
                    onTap: _move,
                  )
                : _OsmPick(lat: _lat, lng: _lng, radius: _radius, onTap: _move),
          ),
          Material(
            elevation: 8,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppDimens.spaceLg,
                AppDimens.spaceMd,
                AppDimens.spaceLg,
                AppDimens.spaceLg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Toque no mapa para marcar o ponto. Raio: $_radius m',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  Slider(
                    value: _radius.toDouble(),
                    min: SavedPlace.minRadiusM.toDouble(),
                    max: SavedPlace.maxRadiusM.toDouble(),
                    divisions: 7,
                    label: '$_radius m',
                    onChanged: (v) => setState(() => _radius = v.round()),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GooglePick extends StatelessWidget {
  const _GooglePick({
    required this.lat,
    required this.lng,
    required this.radius,
    required this.onTap,
  });

  final double lat;
  final double lng;
  final int radius;
  final void Function(double lat, double lng) onTap;

  @override
  Widget build(BuildContext context) {
    final center = g.LatLng(lat, lng);
    return g.GoogleMap(
      initialCameraPosition: g.CameraPosition(
        target: center,
        zoom: radarPersonZoom,
      ),
      myLocationEnabled: true,
      myLocationButtonEnabled: true,
      zoomControlsEnabled: false,
      onTap: (p) => onTap(p.latitude, p.longitude),
      markers: {
        g.Marker(markerId: const g.MarkerId('place'), position: center),
      },
      circles: {
        g.Circle(
          circleId: const g.CircleId('radius'),
          center: center,
          radius: radius.toDouble(),
          fillColor: AppColors.accent.withValues(alpha: 0.18),
          strokeColor: AppColors.primary,
          strokeWidth: 2,
        ),
      },
    );
  }
}

class _OsmPick extends StatelessWidget {
  const _OsmPick({
    required this.lat,
    required this.lng,
    required this.radius,
    required this.onTap,
  });

  final double lat;
  final double lng;
  final int radius;
  final void Function(double lat, double lng) onTap;

  @override
  Widget build(BuildContext context) {
    return FlutterMap(
      options: MapOptions(
        initialCenter: LatLng(lat, lng),
        initialZoom: radarPersonZoom,
        onTap: (_, p) => onTap(p.latitude, p.longitude),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'br.com.radarfamiliar',
        ),
        CircleLayer(
          circles: [
            CircleMarker(
              point: LatLng(lat, lng),
              radius: radius.toDouble(),
              useRadiusInMeter: true,
              color: AppColors.accent.withValues(alpha: 0.18),
              borderColor: AppColors.primary,
              borderStrokeWidth: 2,
            ),
          ],
        ),
        MarkerLayer(
          markers: [
            Marker(
              point: LatLng(lat, lng),
              width: 28,
              height: 28,
              child: const Icon(Icons.place, color: AppColors.tertiary),
            ),
          ],
        ),
      ],
    );
  }
}
