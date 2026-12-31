{ lib
, runCommand
, librsvg
, gawk
, themeName ? "minimal"

  # Optional logo drawn above the prompt and the spinner, e.g. a distro
  # mark. An SVG; null draws nothing. Rasterised to logoWidth at build time
  # by rsvg-convert, in design units like everything else, and never scaled
  # at runtime for the same reason the field is not. logoGap is the space
  # between the logo's bottom edge and the top of the prompt; logo, gap and
  # prompt are then centred on the screen as one block (see minimal.script).
  # niri-splash takes the same logo, width and gap so the logo does not move
  # when the compositor takes over from Plymouth.
, logo ? null
, logoWidth ? 112
, logoGap ? 60

  # Every dimension below is in "design units". They are multiplied by uiScale
  # and rasterised at exactly that size by rsvg-convert, which antialiases.
  # Nothing is resized at runtime: Plymouth's Image.Scale() does not
  # antialias, and putting a curved border through it is what made the pill's
  # corners look jagged.
  #
  # uiScale is therefore the single knob for "the whole prompt is too big or
  # too small", and it costs nothing: it changes the size rsvg rasterises at,
  # not the size of a finished bitmap, so any value stays crisp.
  #
  # The defaults below are sized for taylorpc's initrd framebuffer, which is
  # 1440x900 -- half the panel's native 2880x1800, since simpledrm comes up on
  # the firmware's GOP mode rather than the one amdgpu later sets. Tune
  # against a real boot, not a mockup.
, uiScale ? 1.0

  # The field and its dots have the size and spacing of the Quickshell lock
  # screen's (Lock/LockSurface.qml). Those are written for 1536 units across
  # the screen and drawn at its "Lock screen size" setting (85% when this was
  # matched); this framebuffer is 1440 across, so each number is the lock's
  # times 0.85 * 1440 / 1536 = 0.797, rounded where it has to be a whole
  # pixel. Other hosts get the same shape through uiScale. The solid border
  # and the padlock are this theme's own, on purpose.
, fieldWidth ? 240
, fieldHeight ? 38
  # Half the field height renders as a full pill. Written as a ratio so it
  # stays a pill if fieldHeight changes; SVG clamps rx to half the (inset)
  # height anyway, so anything larger looks identical.
, cornerRadius ? fieldHeight / 2.0
, borderWidth ? 2
  # Space between the field's edge and the dots, the dots and the padlock, and
  # the padlock and the other edge.
, fieldPad ? 16
, bulletSize ? 7.2
  # From one dot's centre to the next.
, bulletStep ? 13
  # Padlock height; width follows from the glyph's aspect. It sits inside the
  # field, so keep it comfortably under fieldHeight.
, lockHeight ? 20
  # The padlock's ink is bottom-heavy -- the solid body outweighs the thin
  # shackle, putting its centre of mass 10.1% of the glyph height below the
  # geometric centre. Centred by geometry it reads as sitting low, but
  # correcting by the full 0.101 overshoots visibly, so this is half of it:
  # 8px above, 10px below. Rather than
  # offset it in the script, the glyph is rendered into a viewBox padded at the
  # bottom, so the bitmap's geometric centre already is the optical centre and
  # plain centring does the right thing. Set to 0 for true geometric centring.
, lockOpticalShift ? 0.05

  # Spinner shown while the rest of boot happens, after Windows 11's boot
  # ring: an arc that orbits clockwise at a steady speed while its length
  # slowly swells from a dot to spinnerArcMax and back, once every
  # spinnerSpins revolutions. The arc's midpoint moves uniformly and the
  # length eases on a cosine, so it never empties and never jumps -- the last
  # frame leads straight into the first because the loop is a whole number of
  # turns.
  #
  # Frames are pre-rendered at build time and injected into the script, so
  # the count here is the only place it is written down. The loop lasts
  # spinnerFrames * spinnerTicks / 50 seconds (84 * 2 / 50 = 3.36 s, so
  # 1.12 s and 28 frames per spin). Rotation wants a fine step, about 13
  # degrees here, or the arc visibly jumps.
  #
  # spinnerArcMin and spinnerArcMax are in turns. The minimum is not 0: an
  # arc whose ends coincide draws nothing in SVG, and this one is meant to be
  # a dot. spinnerSize is the side of the square frame, a little over the
  # ring's diameter plus its stroke so the round caps are not clipped.
  #
  # niri-splash/src/niri-splash.py draws the same ring with the same numbers
  # (RING_*, SPINS, ARC_*, PERIOD); change both together or the spinner jumps
  # at the handoff.
, spinnerSize ? 30
, spinnerRadius ? 12
, spinnerStroke ? 3.6
, spinnerFrames ? 84
, spinnerTicks ? 2
, spinnerSpins ? 3
, spinnerArcMin ? 0.006
, spinnerArcMax ? 0.45

, foreground ? "#e6e6e6"
, background ? "#000000"
  # Border colour after a rejected passphrase. Reverts to foreground as soon
  # as you start typing again.
, errorColour ? "#e05a52"

  # Refresh ticks to hold the field on screen after a passphrase is submitted,
  # before giving up and switching to the spinner. Purely cosmetic: rejection
  # is detected by call sequence, not by this timer, so getting it wrong costs
  # nothing but when the spinner appears on a correct passphrase.
  #
  # In ticks, not seconds, because the script has no clock. The pulse period
  # is the honest way to measure the tick rate -- it is pure tick count -- and
  # it puts refresh() at roughly the documented 50/sec. So 150 is about three
  # seconds. (An earlier 500 here came from timing a spinner flash, which was
  # really measuring how long the rejection took, not how long the grace ran.)
, verifyGraceTicks ? 150

  # While a passphrase is being checked, the whole prompt -- border, padlock
  # and the dots you typed -- pulses. No spinner: the padlock stays. The logo
  # stays solid. pulseSteps is the half-cycle in refresh ticks, so a full
  # breath is 2 * pulseSteps / rate seconds. At ~50/sec, 25 gives about 1.0
  # second. Halve it to double the speed. pulseMin is how far it dims.
, pulseSteps ? 25
, pulseMin ? 0.2

  # Seconds to keep the passphrase field hidden after it is first asked for.
  # On a machine that unlocks over the network the request is answered from
  # the other side several seconds later, and a prompt that flashes up and
  # disappears on every boot reads as a fault; hold it back past that and it
  # is only ever seen when the network unlock did not happen. Typing reveals
  # it immediately, so this can never stop someone entering the passphrase,
  # and once revealed it stays up for the rest of the boot so a rejection
  # re-prompt is instant.
  #
  # Unlike verifyGraceTicks this is real seconds, taken from the elapsed time
  # Plymouth passes to SetBootProgressFunction. An earlier version counted
  # refresh() calls and could not be made to mean anything: the rate measured
  # 75/sec with the spinner animating and 37/sec without it, so the same
  # count was 10 seconds in one configuration and 30 in another.
  #
  # 0 draws the field as soon as it is asked for, which is what a machine
  # with no network unlock wants.
, passwordRevealSeconds ? 0

  # Backstop for passwordRevealSeconds, in refresh() ticks, for the case
  # where Plymouth never delivers boot progress. Make it comfortably longer
  # than the seconds threshold at any plausible tick rate -- observed between
  # 37 and 95 per second on this fleet -- so it only fires when the clock
  # never arrived. 0 reveals on the first refresh, which is what a machine
  # with no network unlock wants.
, passwordRevealTicks ? 0

  # Whether logo and spinner are up from the moment the splash appears. On for
  # a machine that unlocks without asking (TPM2), where there is nothing to
  # wait on and the spinner is an honest "boot is progressing". Off, the
  # screen is black until the passphrase field is drawn or the disk opens,
  # whichever comes first. That is right for a machine that always prompts,
  # and for one that unlocks over the network, where a spinner during the wait
  # would claim progress that has not happened.
  #
  # Either way the rest follows from what actually happens: a prompt shows the
  # logo above the field, an open disk shows logo and spinner (signaled by
  # the unit in modules/components/plymouth.nix), and a mode change takes the
  # logo and spinner down for the rest of the boot.
, showAtStart ? false
}:

let
  # Design units -> output pixels, rounded.
  px = v: toString (builtins.floor (v * uiScale + 0.5));

  # SVG strokes straddle the path, so inset by half the border to keep the
  # outline inside the rendered bitmap.
  inset = borderWidth / 2.0;

  # The nf-fa-lock outline, lifted verbatim from Font Awesome's "lock" glyph
  # (U+F023), which is the contour Nerd Fonts vendors under that name.
  # Embedding the path rather than rasterising text from a font file is
  # deliberate: a font that fails to load, or that lacks the codepoint, does
  # not raise an error. It silently renders .notdef boxes, which is exactly
  # how this theme first shipped a row of tofu where the padlock should be.
  # Font Awesome by Dave Gandy, SIL OFL 1.1.
  lockPath =
    "M320 768V960C320 1101 435 1216 576 1216C717 1216 832 1101 832 960V768Z"
    + "M1152 672C1152 725 1109 768 1056 768H1024V960C1024 1206 822 1408 576 "
    + "1408C330 1408 128 1206 128 960V768H96C43 768 0 725 0 672V96C0 43 43 0 "
    + "96 0H1056C1109 0 1152 43 1152 96Z";

  # Glyph em box, from the font's own metrics.
  lockUnitsW = 1152;
  lockUnitsH = 1408;
  lockWidth = (lockHeight * lockUnitsW + (lockUnitsH / 2)) / lockUnitsH;

  # Transparent padding below the glyph, twice the correction so the shift
  # lands on the midpoint.
  lockPadUnits = builtins.floor (2.0 * lockOpticalShift * lockUnitsH + 0.5);
  lockBoxH = lockUnitsH + lockPadUnits;
  lockRenderH = (lockHeight * lockBoxH + (lockUnitsH / 2)) / lockUnitsH;

  mkFieldSvg = name: stroke: builtins.toFile name ''
    <svg xmlns="http://www.w3.org/2000/svg"
         viewBox="0 0 ${toString fieldWidth} ${toString fieldHeight}">
      <rect x="${toString inset}" y="${toString inset}"
            width="${toString (fieldWidth - borderWidth)}"
            height="${toString (fieldHeight - borderWidth)}"
            rx="${toString cornerRadius}"
            fill="${background}" stroke="${stroke}"
            stroke-width="${toString borderWidth}"/>
    </svg>
  '';

  fieldSvg = mkFieldSvg "field.svg" foreground;
  fieldErrorSvg = mkFieldSvg "field-error.svg" errorColour;

  # Font outlines are Y-up, SVG is Y-down, hence the flip.
  mkLockSvg = name: fill: builtins.toFile name ''
    <svg xmlns="http://www.w3.org/2000/svg"
         viewBox="0 0 ${toString lockUnitsW} ${toString lockBoxH}">
      <g transform="scale(1,-1) translate(0,-${toString lockUnitsH})">
        <path d="${lockPath}" fill="${fill}"/>
      </g>
    </svg>
  '';

  lockSvg = mkLockSvg "lock.svg" foreground;
  lockErrorSvg = mkLockSvg "lock-error.svg" errorColour;

  # A dot in the middle of a box one step wide, so boxes laid side by side
  # space the dots evenly and nothing depends on the dot's fraction of a pixel.
  bulletSvg = builtins.toFile "bullet.svg" ''
    <svg xmlns="http://www.w3.org/2000/svg"
         viewBox="0 0 ${toString bulletStep} ${toString fieldHeight}">
      <circle cx="${toString (bulletStep / 2.0)}" cy="${toString (fieldHeight / 2.0)}"
              r="${toString (bulletSize / 2.0)}" fill="${foreground}"/>
    </svg>
  '';
  # The first box starts left of the padding, so that its dot starts on it.
  bulletLeft = fieldPad - (bulletStep - bulletSize) / 2.0;
  bulletMax = builtins.floor
    ((fieldWidth - 3 * fieldPad - lockWidth + bulletStep - bulletSize)
      / (bulletStep + 0.0));
in
assert lib.assertMsg (builtins.isInt spinnerSpins && spinnerSpins >= 1)
  "plymouth-theme-minimal: spinnerSpins must be a whole number of turns, or the spinner jumps when it loops";
assert lib.assertMsg (spinnerArcMin > 0 && spinnerArcMin < spinnerArcMax && spinnerArcMax < 1)
  "plymouth-theme-minimal: need 0 < spinnerArcMin < spinnerArcMax < 1 (turns)";
runCommand "plymouth-theme-${themeName}"
  {
    nativeBuildInputs = [ librsvg gawk ];

    meta = {
      description =
        "Minimal Plymouth theme: bordered passphrase field with an inset nf-fa-lock padlock";
      license = lib.licenses.mit;
      platforms = lib.platforms.linux;
    };
  }
  ''
    dir="$out/share/plymouth/themes/${themeName}"
    mkdir -p "$dir"

    rsvg-convert -w ${px fieldWidth} -h ${px fieldHeight} \
      ${fieldSvg} -o "$dir/field.png"
    rsvg-convert -w ${px fieldWidth} -h ${px fieldHeight} \
      ${fieldErrorSvg} -o "$dir/field-error.png"
    rsvg-convert -w ${px lockWidth} -h ${px lockRenderH} \
      ${lockSvg} -o "$dir/lock.png"
    rsvg-convert -w ${px lockWidth} -h ${px lockRenderH} \
      ${lockErrorSvg} -o "$dir/lock-error.png"
    rsvg-convert -w ${px bulletStep} -h ${px fieldHeight} \
      ${bulletSvg} -o "$dir/bullet.png"

    # One arc per frame on a square viewBox. Angles are in radians, clockwise
    # from 3 o'clock (SVG is Y-down), so turns are offset by -pi/2 to count
    # from 12 o'clock. spinnerArcMin keeps the endpoints apart, so the arc
    # command always draws and the shortest frame is a round-capped dot.
    # niri-splash's draw_spinner is the same function; keep them in step.
    # awk is here only because the shell has no sin().
    #
    # ring_frames NAME BOX RADIUS STROKE PIXELS writes NAME-00.png onwards and
    # NAME-lines.txt, the script lines that load them into NAME.frames.
    ring_frames() {
      name=$1 box=$2 radius=$3 stroke=$4 pixels=$5
      frames=${toString spinnerFrames}
      : > "$name-lines.txt"
      i=0
      while [ "$i" -lt "$frames" ]; do
        printf '%s.frames[%d] = Image("%s-%02d.png");\n' "$name" "$i" "$name" "$i" \
          >> "$name-lines.txt"
        awk -v i="$i" -v n="$frames" -v s="$box" \
            -v r="$radius" -v w="$stroke" \
            -v k=${toString spinnerSpins} \
            -v lmin=${toString spinnerArcMin} -v lmax=${toString spinnerArcMax} '
          BEGIN {
            pi = 3.141592653589793;
            t = i / n;
            len = lmin + (lmax - lmin) * (0.5 - 0.5 * cos(2 * pi * t));
            mid = k * t;
            a0 = 2 * pi * (mid - len / 2) - pi / 2;
            a1 = 2 * pi * (mid + len / 2) - pi / 2;
            c = s / 2;
            printf "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 %g %g\">", s, s;
            printf "<path d=\"M %.3f %.3f A %g %g 0 %d 1 %.3f %.3f\"", \
              c + r * cos(a0), c + r * sin(a0), r, r, (a1 - a0 > pi), \
              c + r * cos(a1), c + r * sin(a1);
            printf " fill=\"none\" stroke=\"${foreground}\" stroke-width=\"%g\" stroke-linecap=\"round\"/>", w;
            printf "</svg>";
          }' > frame.svg
        rsvg-convert -w "$pixels" -h "$pixels" \
          frame.svg -o "$dir/$(printf '%s-%02d' "$name" "$i").png"
        i=$(( i + 1 ))
      done
    }
    ring_frames spinner ${toString spinnerSize} ${toString spinnerRadius} \
      ${toString spinnerStroke} ${px spinnerSize}

    # The logo block is injected only when there is a logo: Plymouth's script
    # language does not fail loudly on Image() of a missing file, it just
    # yields a sprite that draws nothing and a GetWidth() that misbehaves.
    : > logo-lines.txt
    : > logo-opacity.txt
    ${lib.optionalString (logo != null) ''
      rsvg-convert -w ${px logoWidth} ${logo} -o "$dir/logo.png"
      cat > logo-lines.txt <<'LOGO'
      logo.image = Image("logo.png");
      logo.gap = ${px logoGap};
      # Centre logo + gap + slot as one block, then hang everything off it.
      group.height = logo.image.GetHeight() + logo.gap + slot.height;
      group.top = (screen.height - group.height) / 2;
      slot.y = group.top + logo.image.GetHeight() + logo.gap;
      group.logo = 1;
      logo.sprite = Sprite(logo.image);
      logo.sprite.SetX((screen.width - logo.image.GetWidth()) / 2);
      logo.sprite.SetY(group.top);
      logo.sprite.SetZ(5);
      logo.sprite.SetOpacity(0);
      LOGO
      cat > logo-opacity.txt <<'LOGOOPACITY'
        logo.sprite.SetOpacity(o);
      LOGOOPACITY
    ''}

    sed -e "s/@FIELD_PAD@/${px fieldPad}/g" \
        -e "s/@BULLET_LEFT@/${px bulletLeft}/g" \
        -e "s/@BULLET_MAX@/${toString bulletMax}/g" \
        -e "s/@REVEAL_TICKS@/${toString passwordRevealTicks}/g" \
        -e "s/@REVEAL_SECONDS@/${toString passwordRevealSeconds}/g" \
        -e "s/@SHOW_AT_START@/${if showAtStart then "1" else "0"}/g" \
        -e "s/@VERIFY_GRACE@/${toString verifyGraceTicks}/g" \
        -e "s/@PULSE_STEPS@/${toString pulseSteps}/g" \
        -e "s/@PULSE_MIN@/${toString pulseMin}/g" \
        -e "s/@SPINNER_COUNT@/${toString spinnerFrames}/g" \
        -e "s/@SPINNER_TICKS@/${toString spinnerTicks}/g" \
        -e "s/@SPINNER_INK@/${px (2 * spinnerRadius + spinnerStroke)}/g" \
        -e "/@SPINNER_FRAMES@/r spinner-lines.txt" \
        -e "/@SPINNER_FRAMES@/d" \
        -e "/@LOGO@/r logo-lines.txt" \
        -e "/@LOGO@/d" \
        -e "/@LOGO_OPACITY@/r logo-opacity.txt" \
        -e "/@LOGO_OPACITY@/d" \
        ${./minimal.script} > "$dir/${themeName}.script"

    # NixOS copies the selected theme into the initrd and rewrites any
    # /nix/store/*/share/plymouth/themes prefix to the initrd path, so the
    # absolute store paths written here are patched automatically.
    {
      echo "[Plymouth Theme]"
      echo "Name=Minimal"
      echo "Description=Bordered passphrase field with an inset nf-fa-lock padlock, no prompt text"
      echo "ModuleName=script"
      echo ""
      echo "[script]"
      echo "ImageDir=$dir"
      echo "ScriptFile=$dir/${themeName}.script"
    } > "$dir/${themeName}.plymouth"
  ''
