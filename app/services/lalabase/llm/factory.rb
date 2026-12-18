# frozen_string_literal: true

module Lalabase
  module Llm
    # Picks the right Provider instance for an organisation.
    #
    # ONE resolution path, branching on the org's PACKAGE (KI-Pakete P2, E1-C,
    # doc/ki_pakete_plan.md §6.1):
    #
    #   curated — the package names the credential (BY ID), the tier names the
    #             chat model, and the package names the whole embedding triple.
    #   custom  — the org's own columns, i.e. everything below. `ai_package_id
    #             IS NULL` behaves exactly like a `custom` package, which is why
    #             existing orgs need no data migration.
    #
    # Chat requires the selected tier or a complete own access. System
    # credentials serve chat only through a tier that references them.
    #
    # Embeddings (#for_embeddings) route INDEPENDENTLY of chat, off the org's
    # `embedding_provider` BYOK columns (default → system OpenAI). This lets an org
    # send embeddings to its own sovereign, OpenAI-compatible endpoint while chat
    # stays elsewhere. The embedding dimension is a configurable part of the
    # vector-space triple (doc/embedding_v2_multidim_plan.md §3.2); 1536 is only
    # the default — see resolve_embedding_dims.
    module Factory
      class MissingCredentialError < Provider::Error
        attr_reader :reason, :provider_name

        def initialize(message = nil, reason: nil, provider_name: nil)
          @reason = reason
          @provider_name = provider_name
          super(message || hint)
        end

        def hint(locale: I18n.locale)
          return unless reason

          label = ::AiCredential.provider_display_names[provider_name] || provider_name
          I18n.t("shared.ai.unavailable.#{reason}", provider: label, locale: locale)
        end
      end

      # Keys come from the provider vocabulary (AiCredential::PROVIDER_*), not from
      # repeated literals: these keys ARE the routing contract that
      # AiCredentialProviderRules, the org columns and every provider_name derive
      # from, so a typo here would silently unregister a provider.
      PROVIDER_CLASSES = {
        ::AiCredential::PROVIDER_OPENAI => OpenAiProvider,
        ::AiCredential::PROVIDER_ANTHROPIC => AnthropicProvider,
        ::AiCredential::PROVIDER_OPENAI_COMPATIBLE => OpenAiCompatibleProvider,
        # Gemini via Vertex AI (service-account auth, regional EU endpoint).
        # Registering here is what makes 'google' selectable/activatable again
        # (AiCredentialProviderRules derives from these keys).
        ::AiCredential::PROVIDER_GOOGLE => GoogleVertexProvider
      }.freeze

      # Answer object of .routing_disclosure — see there.
      # `search_on_package_lane`: nil without a package; with one, whether the
      # SERVING space is the package's own lane — the notice states the
      # package's jurisdiction only while that is true.
      Disclosure = Struct.new(:chat_provider_name, :embedding_provider_name,
                              :chat_provider_label, :embedding_provider_label,
                              :package, :search_on_package_lane, keyword_init: true)

      module_function

      # Returns a Provider configured for the org's preferred chat provider.
      #
      # FEATURELESS, and therefore always the ORG's rung (P3): a caller that does
      # not name a feature cannot be a utility path, because "is this helper
      # work?" is a property of the registry row, not of the call. Utility routing
      # is reachable only through #for_feature — which is the point, since the
      # rung has to be paired with a gate that judges the same one.
      def for_chat(organisation)
        build_chat(organisation, utility: false)
      end

      def build_chat(organisation, utility:)
        ensure_ai_enabled!(organisation)
        org = current_chat_organisation(organisation)
        ensure_ai_enabled!(org)
        access = resolve_chat(org, utility: utility)
        Gate.ensure_within_quota!(org, credential: access[:credential])
        instantiate_chat(org, access, utility: utility)
      end
      private_class_method :build_chat

      # THE branch point of E1-C, and the only one in this module: which package
      # governs this org's routing. `ai_package_id IS NULL` and `kind: custom`
      # answer the same nil, so "custom" is the ABSENCE of a curated package
      # rather than a case of its own (§6.1).
      # @return [AiPackage, nil] nil = read the org's own columns
      def curated_package(organisation)
        package = organisation.try(:ai_package)
        package if package&.curated?
      end
      private_class_method :curated_package

      # Utility work has a fixed tier, regardless of the organisation's main choice.
      def curated_chat_tier(organisation, utility: false)
        package = curated_package(organisation)
        return unless package
        return package.utility_tier if utility

        key = organisation.ai_package_tier_key
        package.tier_for(key) if ::AiPackageTier::KEYS.include?(key)
      end

      def curated_chat_credential(organisation, utility: false)
        curated_chat_tier(organisation, utility: utility)&.chat_credential
      end

      # The embedding twin. Same reason for being public.
      # @return [AiCredential, nil]
      def curated_embedding_credential(organisation)
        curated_package(organisation)&.embedding_credential
      end

      def chat_provider_name(organisation, utility: false)
        resolve_chat(organisation, utility: utility)[:provider]
      rescue MissingCredentialError
        nil
      end

      def own_chat_access?(organisation, utility: false)
        resolve_chat(organisation, utility: utility)[:credential].nil?
      rescue MissingCredentialError
        false
      end

      def chat_failure(organisation, utility:)
        resolve_chat(organisation, utility: utility)
        nil
      rescue MissingCredentialError => e
        [e.reason, e.provider_name]
      end

      # Everything the Art. 13 transparency notice may state about this org's
      # routing, from ONE resolution (KI-Pakete P5). `package` is nil under
      # custom semantics — including the physical `kind: custom` row — because
      # a custom setup routes off the org columns, and presenting it as a
      # curated jurisdiction claim would be exactly the notice/routing drift
      # the provider-name methods above exist to prevent.
      #
      # The embedding side is the SEARCH's recipient: the same space choice the
      # :semantic_search read path makes (the held active row, else the
      # configured lane) — NOT embedding_provider_name, which always answers
      # the configured lane. During a staged switch (P4a starts it, P4d's
      # watcher flips it) the two differ, and every query input really goes to
      # the space that SERVES; a notice reading the configured lane would name
      # the new provider while the old one still receives the input (P5
      # review, MAJOR 1).
      #
      # While that window is open, `search_on_package_lane` is false and the
      # notice DROPS the package's jurisdiction line instead of claiming
      # "Europäisch" over input that still flows to the old provider (pre-
      # landing review, KRITISCH 1). The chat input reaches exactly two
      # recipients — the chat provider and the serving search space; the
      # configured lane receives the org's CONTENT via reindexing (tickets,
      # notes, …, covered by the privacy policy), but chatposts are not
      # indexed, so it is deliberately not named here.
      #
      # Show public labels and the serving compatible host. A credential's
      # internal name can identify an account and never belongs in the notice.
      # Chat is resolved WITHOUT `utility:`: the notice sits on the chat page
      # and describes the path the user is about to use, not the helper rung.
      def routing_disclosure(organisation)
        package = curated_package(organisation)
        chat_name = chat_provider_name(organisation)
        provider_name, label_credential, row = search_disclosure_source(organisation, package)
        endpoint = row&.api_base.presence || label_credential&.effective_api_base
        if !row && !package && provider_name == AiCredential::PROVIDER_OPENAI_COMPATIBLE
          endpoint = if organisation.read_attribute_before_type_cast(:embedding_access_token).present?
                       organisation.embedding_api_base
                     else
                       AiCredential.active_for_provider(provider_name)&.effective_api_base
                     end
        end

        Disclosure.new(
          chat_provider_name: chat_name,
          embedding_provider_name: provider_name,
          chat_provider_label: chat_recipient_label(organisation),
          embedding_provider_label: chat_recipient(provider_name, label_credential, endpoint).label,
          package: package,
          search_on_package_lane: package && search_on_package_lane?(row, package)
        )
      end

      def chat_recipient_label(organisation, utility: false)
        recipient_for(resolve_chat(organisation, utility: utility)).label
      rescue MissingCredentialError
        nil
      end

      def own_chat_recipient_label(organisation)
        recipient_for(resolve_chat(organisation, own: true)).label
      rescue MissingCredentialError
        nil
      end

      def tier_recipient_label(tier)
        return unless tier&.usable_for_chat?

        credential_recipient_label(tier.chat_credential)
      end

      def credential_recipient_label(credential)
        return unless credential

        chat_recipient(credential.provider, credential, credential.effective_api_base).label
      end

      # ── live speech recognition (the microphone button) ─────────────────────────
      #
      # A lane of its own: no provider class answers it, it has a protocol of its
      # own (Lalabase::Speech), and the credential of the chat says nothing about
      # it. Who hears a person's voice follows the choice the organisation made for
      # its chat:
      #
      # * Its chat runs on ITS OWN key: speech runs on that key as well, where the
      #   service behind it has live speech recognition, and nowhere else. Such an
      #   organisation chose whom its data goes to; a quiet way around that choice,
      #   through a credential of the operator, would be the one thing it ruled out.
      # * It is on a package: a speech credential of the operator, and only one that
      #   keeps what the package says about the data (AiPackage#admits?).
      # * Everybody else: a speech credential of the operator, and never one that
      #   leaves the EU where the chat credential it chose (its `ai_provider`, which
      #   outlives a removed key: Actors::RemoveAiConfiguration) stays in it, by the
      #   company's seat or by where it processes (#keeps_chat_choice?).
      #
      # Never in the public demo: everybody there is the same person, and the audio
      # comes over a cable connection, which no request limit counts.

      # Why speech has no route, or where it goes: the ONE resolution the gate
      # (FeatureRegistry) and the routing (#for_speech) both read.
      #   refusal        a reason of FeatureRegistry::REASONS, nil when it is usable
      #   provider_name  the routing key the answer is about
      SpeechAccess = Data.define(:refusal, :protocol, :credential, :provider_name)

      # @return [SpeechAccess]
      def speech_access(organisation)
        return no_speech(:speech_not_set_up) if Lalabase::Demo.enabled?

        package = curated_package(organisation)
        return operator_speech_access(package, nil) if package

        # Speech has its own model. An own key still binds the recipient
        # while chat is incomplete, including during initial setup.
        name = AiCredential.normalize_provider(organisation.ai_provider)
        if organisation.ai_access_token.present?
          return no_speech(:own_key_without_speech) if name.nil?

          return own_speech_access(organisation, name)
        end

        operator_speech_access(nil, ::AiCredential.active_for_provider(name || AiCredential::PROVIDER_OPENAI))
      end

      def no_speech(refusal, provider_name = nil)
        SpeechAccess.new(refusal: refusal, protocol: nil, credential: nil, provider_name: provider_name)
      end
      private_class_method :no_speech

      def operator_speech_access(package, chat_credential)
        stored = ::AiCredential.for_speech
        stored = stored.includes(:contracts) if package
        candidates = stored.select { |credential| credential.usable_for?(:speech) }
        return no_speech(:speech_not_set_up) if candidates.empty?

        credential = candidates.detect do |candidate|
          package ? package.admits?(candidate) : keeps_chat_choice?(chat_credential, candidate)
        end
        return no_speech(package ? :speech_outside_package : :speech_outside_choice, candidates.first.provider) unless credential

        SpeechAccess.new(refusal: nil, credential: credential, provider_name: credential.provider,
                         protocol: speech_protocol(credential.provider, credential.effective_api_base))
      end
      private_class_method :operator_speech_access

      # An organisation without a package chose the provider of its chat, and with it
      # where its data goes. A speech credential may be no less European on either
      # axis: an EU seat stays an EU seat, EU processing stays EU processing. Unknown
      # on the speech side counts as outside; a chat credential that is not in the EU
      # (or none at all) promised nothing to keep.
      def keeps_chat_choice?(chat_credential, speech_credential)
        return true unless chat_credential

        eu_seat = ::AiCredential::COMPANY_DOMICILE_EU
        return false if chat_credential.company_domicile == eu_seat && speech_credential.company_domicile != eu_seat
        return false if processes_in_eu?(chat_credential) && !processes_in_eu?(speech_credential)

        true
      end
      private_class_method :keeps_chat_choice?

      # The processing axis as a package reads it: the region, and for Vertex the
      # location of the credential (AiPackage#eu_processing_credential?).
      def processes_in_eu?(credential)
        return credential.region == AiPackage::EU_REGION unless credential.provider == AiPackage::FOREIGN_PROVIDER_IN_EU

        credential.additional_config.to_h['location'].to_s.start_with?(AiPackage::VERTEX_EU_LOCATION_PREFIX)
      end
      private_class_method :processes_in_eu?

      def own_speech_access(organisation, name)
        protocol = speech_protocol(name, organisation.try(:ai_api_base))
        return no_speech(:own_key_without_speech, name) unless protocol

        SpeechAccess.new(refusal: nil, protocol: protocol, credential: nil, provider_name: name)
      end
      private_class_method :own_speech_access

      def speech_protocol(provider_name, api_base)
        Lalabase::Speech::Protocols.for(provider: provider_name, api_base: api_base)
      end
      private_class_method :speech_protocol

      # @return [Lalabase::Speech::Route]
      # @raise [AiDisabledError, MissingCredentialError, QuotaExceededError] in the
      #   order of #build_chat
      def for_speech(organisation)
        ensure_ai_enabled!(organisation)
        access = speech_access(organisation)
        raise MissingCredentialError, "No live speech recognition for this organisation (#{access.refusal})" if access.refusal

        Gate.ensure_within_quota!(organisation, credential: access.credential)
        Lalabase::Speech::Route.new(
          protocol: access.protocol, credential: access.credential, provider_name: access.provider_name,
          model: access.credential&.default_model.presence || access.protocol.default_model,
          api_key: access.credential ? access.credential.access_token : organisation.ai_access_token,
          recipient: speech_recipient_of(access)
        )
      end
      private_class_method :for_speech

      # Whom a person's voice goes to, named before they speak: the label for the
      # page, and a key that changes with it. The page sends the key back, so
      # nobody is heard by a service the page had not named.
      # @return [ChatRecipient, nil] nil where there is no live speech recognition
      def speech_recipient(organisation)
        access = speech_access(organisation)
        speech_recipient_of(access) unless access.refusal
      end

      def speech_recipient_of(access)
        chat_recipient(access.provider_name, access.credential, access.protocol::ADDRESS)
      end
      private_class_method :speech_recipient_of

      ChatRecipient = Data.define(:label, :key)

      # A disclosure for private messages. Include the endpoint in its identity:
      # two compatible providers can share a routing key and a display name.
      def translation_recipient(organisation)
        recipient_for(resolve_chat(organisation, utility: true))
      rescue MissingCredentialError
        nil
      end

      def recipient_for(access)
        chat_recipient(access[:provider], access[:credential], access[:api_base])
      end
      private_class_method :recipient_for

      def served_translation_recipient(provider)
        chat_recipient(provider.provider_name, provider.billing_credential, provider.api_base)
      end

      def chat_recipient(name, credential, endpoint)
        label = credential&.display_name.presence || disclosure_label(name)
        host = recipient_host(endpoint) if endpoint.present? && name == AiCredential::PROVIDER_OPENAI_COMPATIBLE
        label = "#{label} (#{host})" if host.present?
        key = Digest::SHA256.hexdigest([name, credential&.id, endpoint.to_s, label].to_json)
        ChatRecipient.new(label: label, key: key)
      end
      private_class_method :chat_recipient

      def recipient_host(endpoint)
        URI.parse(endpoint).host
      rescue URI::InvalidURIError
        nil
      end
      private_class_method :recipient_host

      # Name the routes before opt-in without sending anything. Helper tasks may
      # have a separate tier. During a switch the live index still serves search.
      def activation_recipients(organisation)
        {
          chat: activation_chat_label(organisation, utility: false),
          utility: activation_chat_label(organisation, utility: true),
          search: activation_embedding_label(organisation, :active),
          indexing: activation_embedding_label(organisation, :configured),
          dictation: activation_speech_label(organisation)
        }.compact
      end

      # An independent speech or search setup may opt in before chat is
      # ready. An operator default alone is no evidence of a search choice.
      def activation_ready?(organisation)
        return true if chat_provider_name(organisation) || chat_provider_name(organisation, utility: true)
        return true if activation_speech_label(organisation)
        return true if organisation.active_embedding_space_id && activation_embedding_label(organisation, :active)

        selected = curated_package(organisation) || organisation.embedding_provider.present? ||
                   organisation.embedding_access_token.present?
        !!(selected && FeatureRegistry.embedding_ready?(organisation))
      rescue MissingCredentialError, ActiveRecord::Encryption::Errors::Decryption
        false
      end

      def activation_chat_label(organisation, utility:)
        access = resolve_chat(organisation, utility: utility)
        activation_label(access[:provider], access[:credential], access[:api_base])
      rescue MissingCredentialError
        nil
      end
      private_class_method :activation_chat_label

      def activation_embedding_label(organisation, space)
        access = embedding_descriptor(organisation, space)
        activation_label(access.provider_name, access.credential, access.api_base)
      rescue MissingCredentialError, ActiveRecord::Encryption::Errors::Decryption
        nil
      end
      private_class_method :activation_embedding_label

      def activation_speech_label(organisation)
        speech = speech_access(organisation)
        activation_label(speech.provider_name, speech.credential, speech.protocol::ADDRESS) unless speech.refusal
      rescue ActiveRecord::Encryption::Errors::Decryption
        nil
      end
      private_class_method :activation_speech_label

      # A credential's internal name can identify an account. Show only its public
      # label and, for compatible services, the actual host without URL parameters.
      def activation_label(name, credential, endpoint)
        label = credential&.display_name.presence
        if name == AiCredential::PROVIDER_OPENAI_COMPATIBLE
          host = recipient_host(endpoint) if endpoint.present?
          return if host.blank?

          label ? "#{label} (#{host})" : host
        else
          # Two accounts with the same display name can be at different providers.
          [disclosure_label(name), label].compact.uniq.join(' – ')
        end
      end
      private_class_method :activation_label

      # The search recipient for the disclosure: the held active row when one
      # exists (same space choice as the :active read path), else the
      # configured lane. Returns [provider_name, label_credential, row].
      #
      # Deliberately NOT embedding_descriptor: the notice needs a NAME, not a
      # buildable provider — going through the descriptor would resolve the
      # row a second time and decrypt an API key on every chat page render
      # just to reach a display label (pre-landing review, points 2 + 4). The
      # BYOK check therefore reads the CIPHERTEXT's presence, not the token.
      #
      # Degrades instead of raising: the notice sits on the chat page, and a
      # broken space pin must not take the chat down with the search — name
      # the row's provider, drop the label source. Same breadth as
      # active_space_credential_error, which exists for this fault.
      def search_disclosure_source(organisation, package)
        row = active_space_row(organisation)
        if row
          byok = row.read_attribute_before_type_cast(:access_token).present?
          [row.embedding_provider, byok ? nil : space_credential(row), row]
        else
          [embedding_provider_name(organisation), package&.embedding_credential, nil]
        end
      rescue StandardError
        [row&.embedding_provider || embedding_provider_name(organisation), nil, row]
      end
      private_class_method :search_disclosure_source

      # Is the SERVING space the package's own lane? Compared via the row's
      # credential pin, not the triple: two EU presets can produce an
      # identical triple on different endpoints (see embedding_identity_of),
      # while the pin IS the endpoint-and-company identity the jurisdiction
      # claim rests on — a same-company row with a different model still
      # processes in the same legal space. No row means the configured lane
      # serves, which for a package org is the package lane by definition.
      # A row without a pin fails closed: an unproven identity claims nothing.
      def search_on_package_lane?(row, package)
        return true if row.nil?

        row.ai_credential_id.present? && row.ai_credential_id == package.embedding_credential_id
      end
      private_class_method :search_on_package_lane?

      def disclosure_label(provider_name)
        ::AiCredential.provider_display_names[provider_name]
      end
      private_class_method :disclosure_label

      # The two vector spaces an org has (embedding v2 PR 6a, series plan §5.3):
      #
      #   :configured — where NEW embeddings go (the org's embedding_* columns, else
      #                 the system credential). Every write/build path.
      #   :active     — which space SERVES queries (organisations.active_embedding_space_id
      #                 → embedding_spaces snapshot). Every read path.
      #
      # Separating them is the whole point of the staged switch: a config change alone
      # must NOT move serving, or retrieval breaks for the entire build window (B1).
      SPACES = %i[active configured].freeze

      # Returns the embedding provider for the org in the given space.
      #
      # `space:` is a MANDATORY kwarg with NO default, deliberately. Both conceivable
      # defaults carry a SILENT failure mode — :configured would let a new read path
      # embed queries against the wrong space (B1 itself), :active would let a new
      # write path fill the space it is supposed to be replacing. This lane's faults
      # are silent by nature, so the one loud option wins: a caller that does not say
      # gets an ArgumentError instead of a plausible-looking wrong answer.
      def for_embeddings(organisation, space:)
        ensure_ai_enabled!(organisation)
        descriptor = embedding_descriptor(organisation, space)
        # Quota gate (S3): AFTER the opt-in gate (fail-closed order). Inert unless
        # the resolved embedding credential is included_in_quota; raises
        # QuotaExceededError when the monthly budget + grace buffer are exhausted.
        # Judged on the descriptor's OWN credential (P0): for :active that is the
        # credential of the SERVED space — the one actually about to be billed.
        # A BYOK descriptor carries no credential, so the gate is inert even when
        # the org's CURRENT columns would resolve to a quota credential; gate and
        # routing must judge the same call the same way.
        Gate.ensure_within_quota!(organisation, credential: descriptor.credential)
        build_provider(descriptor, organisation)
      end

      # Feature-keyed routing (doc/ai_feature_registry_plan.md R1): reads the SAME
      # registry row Organisation#ai_available_for? uses to select the lane and tier.
      #
      # ADVISORY-FREE by design: this method only routes. It asks no availability
      # question and skips no gate — the lane entry points above still run
      # ensure_ai_enabled! and Gate.ensure_within_quota! themselves, which is what
      # keeps the fail-closed guarantee independent of any UI pre-check (§7.3).
      #
      # @param lane [Symbol, nil] required for a multi-lane feature (repository
      #   indexing builds both) — there is no safe default when the lanes route to
      #   different providers.
      # @param space [Symbol] mandatory on the embedding lane, for the same reason
      #   for_embeddings demands it: both conceivable defaults fail SILENTLY.
      def for_feature(key, organisation, lane: nil, space: nil)
        feature = FeatureRegistry.fetch(key)
        return for_speech(organisation) if effective_lane(feature, lane) == :speech

        if effective_lane(feature, lane) == :embedding
          raise ArgumentError, "Feature #{key.inspect} needs an embedding space (space: :active | :configured)" if space.nil?

          return for_embeddings(organisation, space: space)
        end

        # Loud on a surplus space: (adversarial review B4) — silently ignoring it
        # would let a caller believe it addressed a vector space while routing
        # chat, the same silent-failure class the space: kwarg exists to prevent.
        raise ArgumentError, "Feature #{key.inspect} routes the chat lane — space: does not apply" unless space.nil?

        build_chat(organisation, utility: feature.utility?)
      end

      def effective_lane(feature, lane)
        return feature.lanes.first if lane.nil? && !feature.multi_lane?
        raise ArgumentError, "Feature #{feature.key.inspect} spans #{feature.lanes.inspect} — pass lane:" if lane.nil?
        raise ArgumentError, "Feature #{feature.key.inspect} has no #{lane.inspect} lane" unless feature.lanes.include?(lane)

        lane
      end
      private_class_method :effective_lane

      # The org's embedding vector space as the provenance triple
      # {embedding_provider:, embedding_model:, embedding_dims:} — WITHOUT the
      # ai_enabled/quota gates: this feeds a local sidecar READ
      # (Embeddings::NearestNeighbors, embedding v2 PR 4b) — no data egress, no API
      # spend — and that read must keep serving while a quota is exhausted. Both
      # properties are pinned in factory_spec.
      #
      # The two spaces answer from DIFFERENT authorities, and that asymmetry is
      # load-bearing (sheet §0.1):
      #
      #   :configured — the triple is only known AFTER the provider is built, because
      #                 the provider class decides the effective model.
      #   :active     — the SNAPSHOT ROW is the truth. It must not be re-derived through
      #                 the provider: OpenAiProvider and GoogleVertexProvider answer
      #                 #default_embedding_model from a CONSTANT and ignore the
      #                 configured model, so a round-trip through them would silently
      #                 relabel an old space as the current one.
      def embedding_space_for(organisation, space:)
        validate_space!(space)
        row = space == :active ? active_space_row(organisation) : nil
        return row.triple if row

        # No pointer yet (fresh org before its first embed, series plan §5.3) → the
        # effective config IS the active space.
        #
        # A pointer that is SET but does not resolve lands here too — deliberately, since
        # raising on every query would be worse — but it is a DATA FAULT and gets a
        # warn log from #active_space_row so it cannot hide in the legitimate case
        # (review finding R3). A pointer that DOES resolve is always used; nothing here
        # second-guesses it.
        ::Lalabase::Indexer::EmbeddingColumns.from(
          build_provider(configured_descriptor(organisation), organisation)
        )
      end

      # The vector-space triple this org WOULD write into with `package` selected
      # — the question P2's switch guard (Actors::SelectAiPackage) and the
      # customer catalogue (AiPackage#embedding_switch_for?) both hang on.
      #
      # It exists instead of reading the package's three columns directly because
      # both sides of that comparison must come from the SAME derivation:
      # OpenAiProvider and GoogleVertexProvider answer #default_embedding_model
      # from a CONSTANT (see #embedding_space_for), so the triple a package
      # PRODUCES is not always the triple it DECLARES. Comparing a declared
      # triple against a derived one would report a switch where there is none —
      # and this guard's whole job is telling those two apart.
      #
      # Gate-free like #embedding_space_for, and for the same reason: it answers
      # a question ABOUT routing without performing any (no egress, no spend).
      # @param package [AiPackage, nil] nil = the custom reading (E1-C)
      # NOTE: the switch guard no longer reads this — it needs the lane's IDENTITY,
      # not just its triple (#embedding_identity_for). Kept as the standalone
      # provenance question and expressed AS a projection of that identity, so the
      # triple has exactly one derivation rather than a second one drifting beside
      # it. Currently spec-only; P4's guided migration is its intended caller.
      def embedding_triple_for(organisation, package:)
        embedding_identity_for(organisation, package: package)[:triple]
      end

      # The system credential an EMBEDDING run of this org would BILL — nil on BYOK
      # and therefore "not metered".
      #
      # Resolved through #configured_descriptor, i.e. the SAME code the run itself
      # travels, rather than re-deriving the package/BYOK/system branch. That is the
      # whole point of the seam: #437's first quota fix asked
      # Gate.quota_relevant?(org, provider_name), which routes through
      # AiCredential.active_for_provider — the single `active: true` row per provider
      # name. A curated package references an ENABLED row instead
      # (#resolve_embedding_credentials:936-937 takes package.embedding_credential
      # without ever consulting active_for_provider). With two openai_compatible rows
      # side by side — the normal case for the EU packages, §4.1 — those are DIFFERENT
      # rows, so the pre-check judged one credential's included_in_quota flag while the
      # run booked another's, and the silent direction is the expensive one: no
      # warning, the run starts, the month's budget goes.
      #
      # Three callers ask this same question about the same run — the P4b dialog
      # before it starts, Embeddings::SwitchProgress while it runs, and the gate at
      # the provider build that actually stops it. A hand-written copy per caller is
      # how the dialog comes to say "covered" about a run the page reports as paused.
      #
      # Raises like every other configured-lane resolution (MissingCredentialError <
      # Provider::Error) — an unresolvable lane is not a quota statement, and callers
      # rescue it as such rather than reading a nil as "free".
      # ⚠️ OMITTING `package:` and passing `package: nil` are DIFFERENT questions, the
      # same asymmetry #configured_descriptor and #resolve_embedding_credentials
      # already carry: omitted means "the lane this org is on now" (its curated
      # package, if any), while an explicit nil is the CUSTOM reading of E1-C — the
      # lane it would be on with no package at all. The P4b dialog needs the second
      # for the way back; Embeddings::SwitchProgress needs the first.
      # @param package [AiPackage, nil] the lane to judge; see the warning above
      # @return [AiCredential, nil] nil on BYOK
      def embedding_billing_credential(organisation, package: curated_package(organisation))
        configured_descriptor(organisation, package).credential
      end

      # Would routing this org through `package` MOVE its embedding lane? The ONE
      # answer both doors ask — the card grid (via AiPackage#embedding_switch_for?)
      # and Actors::SelectAiPackage — so the greyed-out card and the direct POST can
      # never disagree about what is on offer.
      #
      # `package: nil` is the DESELECTION question, and it is a real question: the
      # way back to "Eigene Konfiguration" can move the lane just as much as the way
      # in. The custom card asks it for exactly that reason.
      #
      # FAIL CLOSED on an unresolvable side: "cannot prove this is a no-op" and "is a
      # switch" need the same answer at the one guard standing between a customer and
      # a silently empty search.
      # @param package [AiPackage, nil] nil = the custom reading (E1-C)
      def embedding_switch?(organisation, package:)
        return false if organisation.nil?

        embedding_identity_for(organisation, package: package) != current_embedding_identity(organisation)
      rescue Provider::Error
        true
      end

      # The vector space an org writes into, as the pair that actually IDENTIFIES it:
      # the provenance triple AND the ENDPOINT the vectors come from.
      #
      # The triple alone does not identify the deployment, and P2 is what makes that
      # reachable for customers. Two openai_compatible credentials side by side
      # (Mistral FR next to IONOS DE — the normal case for the EU packages, §4.1)
      # serving the same model name at the same dimension produce an IDENTICAL triple.
      # A triple-only guard waves that move through as a no-op: every following vector
      # then comes from a different deployment, mixed into the same space, while the
      # jurisdiction badge keeps naming the package the customer picked. That is not a
      # performance detail — it is the Art. 13 statement the package is sold on.
      #
      # The ENDPOINT is the identity, deliberately NOT the credential id. A credential
      # row is a billing/pin fact, not a vector-space property: a curated package
      # almost always references its own row, so keying on the id would classify every
      # first package selection as a switch and freeze P2 whole instead of guarding it.
      # Two credentials pointing at the same api_base are the same deployment and their
      # vectors stay comparable; two different api_bases are two different services no
      # matter how alike the model names look. nil == nil covers the vendor-default
      # case (plain openai on both sides), which is exactly the same-lane pick P2 means
      # to allow.
      # @param package [AiPackage, nil] nil = the custom reading (E1-C)
      def embedding_identity_for(organisation, package:)
        embedding_identity_of(configured_descriptor(organisation, package), organisation)
      end

      # The identity of the space the org writes into TODAY — the "before" side.
      # A separate entry point rather than a default argument, because `package: nil`
      # already means "the custom reading" and must not collide with "whatever this
      # org currently has" (same reason #embedding_space_for and #embedding_triple_for
      # are two methods rather than one with a magic default).
      def current_embedding_identity(organisation)
        embedding_identity_of(configured_descriptor(organisation), organisation)
      end

      def embedding_identity_of(descriptor, organisation)
        { triple: ::Lalabase::Indexer::EmbeddingColumns.from(build_provider(descriptor, organisation)),
          api_base: descriptor.api_base.presence }
      end
      private_class_method :embedding_identity_of

      # Returns a provider for ONE specific HELD space, built from that space's own
      # credential snapshot — the roll-back path (review blocker B2).
      #
      # Why this exists next to #for_embeddings: a roll-back delta-reindexes a space
      # that is neither :active nor :configured (the pointer still names the new space,
      # the columns already name the new endpoint). Without the snapshot a BYOK org
      # would have to re-enter its old credentials mid-incident, which is precisely the
      # scenario B2 rejected the single-value snapshot for.
      def for_embedding_space(embedding_space, organisation)
        ensure_ai_enabled!(organisation)
        # Cross-tenant guard (review finding R4): a foreign space would contribute ITS
        # BYOK credential snapshot and stamp ITS triple. Unreachable through today's
        # only caller (the rollback task filters by organisation_id), but this method
        # becomes reachable from the 6b admin UI, and a credential crossing a tenant
        # boundary must fail loudly rather than depend on a caller's diligence.
        unless embedding_space.organisation_id == organisation&.id
          raise Provider::Error,
                "Embedding space #{embedding_space.id} does not belong to organisation #{organisation&.id.inspect}"
        end

        descriptor = descriptor_from_space(embedding_space)
        Gate.ensure_within_quota!(organisation, credential: descriptor.credential)
        build_provider(descriptor, organisation)
      end

      # The effective embedding credentials of the CONFIGURED space, for snapshotting
      # into an embedding_spaces row (Embeddings::EnsureSpace). Returns nil SECRETS on
      # the system-credential path on purpose — the snapshot must record "resolve the
      # system credential", not a copy of it, so a rotation keeps applying.
      #
      # ai_credential_id is the one system-path value that IS written, and it does not
      # break that contract: it is no secret, and it freezes no rotation — the token is
      # still resolved live off the credential record. What it freezes is the
      # ASSIGNMENT space→credential, which is exactly its purpose (P0,
      # doc/ki_pakete_plan.md §7b.2). See #space_credential for the failure it prevents.
      # @return [Hash] :api_base, :access_token, :organization_id, :ai_credential_id
      def embedding_credentials_for(organisation)
        package = curated_package(organisation)
        # A curated space is pinned to the PACKAGE's credential, never to the
        # provider's standard one — that assignment is exactly what the pin
        # freezes, and for the EU packages the two are routinely different rows
        # under one provider name (§7b.2). BYOK columns do not apply here: the
        # package governs this lane, so there is no own-secret case to snapshot.
        if package
          credential = package.embedding_credential
          return { api_base: nil, access_token: nil, organization_id: nil,
                   ai_credential_id: (credential.id if credential&.enabled?) }
        end

        provider_name = embedding_provider_name(organisation)
        if organisation_has_own_embedding?(organisation, provider_name)
          return { api_base: organisation.embedding_api_base,
                   access_token: organisation.embedding_access_token,
                   organization_id: organisation.embedding_organization_id,
                   # BYOK rows carry their own secret — no system credential to pin.
                   ai_credential_id: nil }
        end

        credential = AiCredential.active_for_provider(provider_name)
        # A credential that is missing or disabled leaves the pin NULL: the row then
        # keeps resolving by provider name and fails at build time exactly as it does
        # today, rather than pinning an id already known not to work.
        { api_base: nil, access_token: nil, organization_id: nil,
          ai_credential_id: (credential.id if credential&.enabled?) }
      end

      # Diagnostic seam for Embeddings::SpaceAlignment: does the ACTIVE space still
      # resolve the credential its reads run on?
      #
      # The alignment gate compares TRIPLES, and #embedding_space_for(:active) answers
      # from the snapshot row without ever touching a credential. So a space whose PIN
      # names a deleted, disabled or foreign-provider credential passes that gate as
      # "aligned" while every query embedding raises — the one failure mode the pin
      # introduced (P0) and the only one no check could see.
      #
      # Deliberately narrow: gate-free like #embedding_space_for (a read-only diagnostic
      # must not depend on ai_enabled or a quota), and nil for BYOK rows and orgs without
      # a pointer, which resolve no system credential at all. Goes through
      # #system_credentials rather than #space_credential so it exercises the SAME reads
      # the serving path does, including the access_token decryption.
      # @return [StandardError, nil] nil when the credential resolves or none is needed
      def active_space_credential_error(organisation)
        row = active_space_row(organisation)
        return nil if row.nil? || row.access_token.present?

        system_credentials(row)
        nil
      rescue StandardError => e
        e
      end

      # Everything needed to build a provider for ONE space: the routing key, the
      # model/dims to use, and the credentials to use them with. `credential` is
      # the resolved system AiCredential (nil on BYOK paths) — carried so the
      # quota gate and the usage attribution judge the SAME credential the call
      # runs on instead of re-resolving by provider name (P0).
      Descriptor = Struct.new(:provider_name, :model, :dims, :api_key, :organization_id,
                              :api_base, :additional_config, :credential, keyword_init: true)

      # @param space [Symbol] one of SPACES
      def embedding_descriptor(organisation, space)
        validate_space!(space)
        return configured_descriptor(organisation) unless space == :active

        active_descriptor(organisation) || configured_descriptor(organisation)
      end
      private_class_method :embedding_descriptor

      def validate_space!(space)
        return if SPACES.include?(space)

        raise ArgumentError, "Unknown embedding space #{space.inspect} (known: #{SPACES.join(', ')})"
      end
      private_class_method :validate_space!

      # The curated package's embedding slot, else the org BYOK columns, else the
      # system AiCredential. `package` is threaded rather than re-resolved so a
      # HYPOTHETICAL package (#embedding_triple_for) travels the identical path
      # as the org's real one — the comparison is only honest if both sides are
      # built by the same code.
      def configured_descriptor(organisation, package = curated_package(organisation))
        provider_name = package ? package.embedding_credential&.provider : org_embedding_provider_name(organisation)
        creds = resolve_embedding_credentials(provider_name, organisation, package)
        Descriptor.new(provider_name: provider_name, model: creds[:model],
                       dims: resolve_embedding_dims(organisation, creds[:additional_config], package),
                       api_key: creds[:api_key], organization_id: creds[:organization_id],
                       api_base: creds[:api_base], additional_config: creds[:additional_config],
                       credential: creds[:credential])
      end
      private_class_method :configured_descriptor

      # The SERVED space, rebuilt from its snapshot row. NULL credentials mean "resolve
      # the system credential" (B2) — the row deliberately stores no copy of it.
      # @return [Descriptor, nil] nil when the org has no pointer yet
      def active_descriptor(organisation)
        row = active_space_row(organisation)
        row && descriptor_from_space(row)
      end
      private_class_method :active_descriptor

      # A descriptor for any held space row. Shared by the active-space resolution and
      # the roll-back path, so both read a snapshot the same way.
      def descriptor_from_space(row)
        credentials = row.access_token.present? ? byok_credentials(row) : system_credentials(row)
        Descriptor.new(provider_name: row.embedding_provider, model: row.embedding_model,
                       dims: row.embedding_dims, **credentials)
      end
      private_class_method :descriptor_from_space

      def byok_credentials(row)
        { api_key: row.access_token, organization_id: row.organization_id,
          api_base: row.api_base, additional_config: nil, credential: nil }
      end
      private_class_method :byok_credentials

      def system_credentials(row)
        credential = space_credential(row)
        { api_key: credential.access_token, organization_id: credential.organization_id,
          # The row's own api_base wins: an operator may have snapshotted a specific
          # endpoint for this space even while its secret comes from the system.
          #
          # Falls back through #effective_api_base, NOT through the legacy
          # additional_config['uri_base'] alone: the curated snapshot deliberately
          # records no endpoint (embedding_credentials_for pins the credential id and
          # lets rotation keep applying), and the three EU presets fill the api_base
          # COLUMN. Reading only the legacy JSON key therefore built an endpoint-less
          # provider on the ACTIVE leg for exactly the packages P2 ships — configured
          # writes worked, query embeddings did not.
          api_base: row.api_base.presence || credential.effective_api_base,
          additional_config: credential.additional_config,
          # Whatever #space_credential resolved travels on, so the quota gate and the
          # usage attribution (P0) judge the credential the call actually runs on —
          # for a pinned row that is the PIN, not the provider's active slot.
          credential: credential }
      end
      private_class_method :system_credentials

      # Which system credential serves this space (P0, doc/ki_pakete_plan.md §7b.2).
      #
      # A PIN addresses exactly ONE credential and never degrades to the provider
      # default. With two openai_compatible system credentials side by side (Mistral FR
      # next to IONOS DE — the normal case for the EU packages), name resolution hands
      # the space built for one of them the OTHER one's key: the right snapshot endpoint
      # (row.api_base) with the wrong token, plus a mis-attributed metering record. That
      # silent swap is the bug this column exists to prevent, so a pin that no longer
      # resolves fails LOUDLY instead of being replaced.
      #
      # NULL is not a fault: rows written before the pin existed, and rows whose
      # credential was deleted (FK on_delete: :nullify degrades them back), mean "the
      # provider's default" and keep resolving by name. Deliberately not backfilled.
      #
      # The pin must also NAME THE SAME PROVIDER as the row. Unreachable while
      # EnsureSpace is the only writer (it pins what active_for_provider returned for
      # exactly this provider), but P1 hands the column to admin CRUD — and a google
      # credential pinned to an openai_compatible space would send a Vertex
      # service-account JSON as the bearer token to the row's endpoint. That fails as an
      # opaque 401 from a third party; the same failure class this column prevents, only
      # from the other side, so it is checked here rather than trusted to the caller.
      #
      # The PURPOSE is asked here too, not only on the :configured leg: one question
      # must have one answer. Without it the gate said no, the configured (write) leg
      # raised and the active (query) leg happily kept embedding search terms on the
      # same chat-only credential — three answers about one credential.
      def space_credential(row)
        if row.ai_credential_id.present?
          pinned = AiCredential.find_by(id: row.ai_credential_id)
          if pinned&.enabled? && pinned.provider == row.embedding_provider
            ensure_embedding_purpose!(pinned)
            return pinned
          end

          raise MissingCredentialError,
                "Pinned credential #{row.ai_credential_id} for embedding space #{row.id} is missing, " \
                "disabled or not a #{row.embedding_provider.inspect} credential " \
                '— refusing to fall back to the provider default'
        end

        credential = AiCredential.active_for_provider(row.embedding_provider)
        if credential&.enabled?
          ensure_embedding_purpose!(credential)
          return credential
        end

        raise MissingCredentialError,
              "No active credential configured for provider #{row.embedding_provider.inspect} " \
              "(active embedding space #{row.id})"
      end
      private_class_method :space_credential

      # Reads the pointer row WITHOUT going through organisation.active_embedding_space.
      #
      # That association carries acts_as_tenant's default scope, and this app runs
      # require_tenant = true (config/initializers/acts_as_tenant.rb): under a FOREIGN
      # ambient tenant the association would resolve to nil, and the caller would fall
      # back to the configured space — B1 broken again, by a different route and just
      # as silently. The explicit organisation_id predicate makes the read independent
      # of ambient state while keeping the cross-org guarantee (house style of
      # Embeddings::OrphanGc and Embeddings::SpaceAlignment).
      def active_space_row(organisation)
        return nil if organisation.nil? || organisation.active_embedding_space_id.blank?

        row = ActsAsTenant.without_tenant do
          ::EmbeddingSpace.find_by(id: organisation.active_embedding_space_id,
                                   organisation_id: organisation.id)
        end
        warn_dangling_pointer(organisation) if row.nil?
        row
      end
      private_class_method :active_space_row

      # A pointer that is SET but resolves to nothing is a data fault, not a fresh org:
      # the row was deleted (the FK nullifies on delete, so this needs a lost UPDATE or a
      # cross-org id) while the column still names it. The caller falls back to the
      # configured space — better than raising on every query — but the fallback would
      # otherwise be indistinguishable from the legitimate "no pointer yet" case, and the
      # org would quietly serve from a space nobody chose (review finding R3).
      def warn_dangling_pointer(organisation)
        Rails.logger.warn(
          "Lalabase::Llm::Factory: organisation #{organisation.id} points at embedding space " \
          "#{organisation.active_embedding_space_id}, which does not resolve — falling back to the " \
          'configured space. Check organisations.active_embedding_space_id.'
        )
      end
      private_class_method :warn_dangling_pointer

      # Provider construction from a descriptor. Pure ivar assignment — no API call,
      # no validation.
      def build_provider(descriptor, organisation)
        klass = PROVIDER_CLASSES.fetch(descriptor.provider_name) do
          raise Provider::Error, "Unknown LLM provider: #{descriptor.provider_name.inspect}"
        end
        klass.new(api_key: descriptor.api_key, organisation_id_param: descriptor.organization_id,
                  organisation: organisation, uri_base: descriptor.api_base,
                  embedding_model: descriptor.model, additional_config: descriptor.additional_config,
                  embedding_dims: descriptor.dims, billing_credential: descriptor.credential,
                  operator_endpoint: operator_endpoint?(descriptor.api_base, descriptor.credential))
      end
      private_class_method :build_provider

      # Did an operator choose this endpoint? Only when it is exactly the one an
      # AiCredential names. A BYOK endpoint comes with no credential, and a space row
      # whose own api_base differs from its credential's is not the operator's choice
      # either. Everything that is not provably the operator's is judged again for every
      # request (PublicEndpointAdapter); a self-hosted model server next to the app
      # belongs on a system credential for exactly that reason.
      def operator_endpoint?(api_base, credential)
        credential.present? && api_base.present? && api_base == credential.effective_api_base
      end
      private_class_method :operator_endpoint?

      # Diagnostics send only synthetic content. Listing an own access is
      # possible during setup, including while a package governs real work.
      def chat_probe(organisation)
        org = current_chat_organisation(organisation)
        instantiate_chat(org, resolve_chat(org, probe: true), probe: true)
      end

      def own_chat_probe(organisation)
        org = current_chat_organisation(organisation)
        instantiate_chat(org, resolve_chat(org, own: true, probe: true), own: true, probe: true)
      rescue MissingCredentialError
        nil
      end

      # Read the complete assignment in a single statement. This avoids
      # mixing an old organisation, a new tier and a cached credential.
      def current_chat_organisation(organisation)
        raise MissingCredentialError.new(reason: :no_credential) unless organisation.is_a?(::Organisation) && organisation.persisted?

        ::Organisation.uncached do
          ::Organisation.eager_load(ai_package: { tiers: :chat_credential }).where(id: organisation.id).to_a.first ||
            raise(MissingCredentialError.new(reason: :no_credential))
        end
      end
      private_class_method :current_chat_organisation

      # Both the registry and execution read this assignment. A dangling
      # reference is a failed package lookup, never an implicit deselection.
      def resolve_chat(organisation, utility: false, own: false, probe: false)
        raise MissingCredentialError.new(reason: :no_credential) unless organisation

        package = organisation.try(:ai_package) unless own
        if package&.curated?
          tier = curated_chat_tier(organisation, utility: utility)
          raise MissingCredentialError.new(reason: utility ? :missing_utility_tier : :missing_tier) unless tier

          return tier_access(tier)
        end
        raise MissingCredentialError.new(reason: :unsuitable_access) if !own && organisation.try(:ai_package_id) && package&.kind != 'custom'

        own_access(organisation, probe: probe)
      rescue ActiveRecord::Encryption::Errors::Decryption
        raise MissingCredentialError.new(reason: :unsuitable_access)
      end
      private_class_method :resolve_chat

      def own_access(org, probe:)
        name = AiCredential.normalize_provider(org.try(:ai_provider))
        raise MissingCredentialError.new(reason: :missing_provider) if name.nil?
        raise MissingCredentialError.new(reason: :unsupported_provider, provider_name: name) unless PROVIDER_CLASSES.key?(name)
        raise MissingCredentialError.new(reason: :no_credential, provider_name: name) if org.try(:ai_access_token).blank?
        raise MissingCredentialError.new(reason: :own_vertex, provider_name: name) unless AiCredential.own_chat_providers.include?(name)
        raise MissingCredentialError.new(reason: :unsuitable_access, provider_name: name) unless org.own_ai_token_usable?(name)
        raise MissingCredentialError.new(reason: :missing_model, provider_name: name) unless probe || org.preferred_chat_model.present?

        { provider: name, api_key: org.ai_access_token, organization_id: org.ai_organization_id,
          api_base: org.ai_api_base, chat_model: org.preferred_chat_model.presence, credential: nil }
      end
      private_class_method :own_access

      def tier_access(tier)
        credential = tier.chat_credential
        reason = tier.chat_failure
        raise MissingCredentialError.new(reason: reason, provider_name: credential&.provider) if reason

        { provider: credential.provider, tier_id: tier.id, api_key: credential.access_token,
          organization_id: credential.organization_id, api_base: credential.effective_api_base,
          chat_model: tier.effective_chat_model, display_name: credential.display_name.presence,
          additional_config: credential.additional_config, credential: credential }
      end
      private_class_method :tier_access

      def instantiate_chat(org, access, **options)
        klass = PROVIDER_CLASSES.fetch(access[:provider])
        klass.new(api_key: access[:api_key], organisation_id_param: access[:organization_id],
                  organisation: org, uri_base: access[:api_base], chat_model: access[:chat_model],
                  provider_name: access[:display_name], additional_config: access[:additional_config],
                  billing_credential: access[:credential], chat_guard: chat_guard(org, access, options),
                  operator_endpoint: operator_endpoint?(access[:api_base], access[:credential]))
      end
      private_class_method :instantiate_chat

      # Never swap destinations during a tool loop. Check the effective
      # access, including rotation without a timestamp change, immediately
      # before dispatch. No lock is held across a network request.
      def chat_guard(org, access, options)
        original = chat_signature(org, access)
        lambda do
          current = current_chat_organisation(org)
          raise MissingCredentialError unless options[:probe] || current.ai_enabled?

          latest = resolve_chat(current, **options)
          raise MissingCredentialError unless original == chat_signature(current, latest)
        rescue MissingCredentialError
          raise MissingCredentialError.new(reason: :access_changed)
        end
      end
      private_class_method :chat_guard

      def chat_signature(org, access)
        credential = access[:credential]
        Digest::SHA256.digest([org.id, org.ai_enabled?, org.ai_package_id,
                               access.except(:credential), credential&.id, credential&.included_in_quota?].to_json)
      end
      private_class_method :chat_signature

      # GDPR org-level opt-in gate (audit 2026-07-03, item 1.2): no tenant content
      # may leave towards an LLM provider unless an org admin explicitly enabled
      # AI features.
      #
      # Enforcement model — read before "cleaning up" checks elsewhere:
      # * This raise is the BACKSTOP GUARANTEE. The legacy seam
      #   Organisation#ai_client delegates here, so both seams share one
      #   implementation.
      # * Pipeline entry points (EmbeddingProcessingService, indexer jobs,
      #   reindex/reprocessing services) additionally PRE-check ai_enabled? —
      #   those are quiet-skip/UX optimisations so jobs don't fail on an
      #   expected state. They may be removed without opening a bypass;
      #   this gate may not.
      def ensure_ai_enabled!(organisation)
        return if organisation&.ai_enabled?

        raise AiDisabledError, "AI features are not enabled for organisation #{organisation&.id || '(none)'}"
      end

      # The CONFIGURED embedding provider: the package's embedding credential
      # when one governs, else the org's own choice — i.e. where new embeddings
      # go, not necessarily where search reads (that is the :active space).
      # Public for the same reason as #chat_provider_name — the feature
      # registry reads it, and a second derivation is a second answer. The
      # Art. 13 notice deliberately does NOT read it any more: it names the
      # search's recipient via routing_disclosure (P5 review, MAJOR 1).
      def embedding_provider_name(organisation)
        package = curated_package(organisation)
        return package.embedding_credential&.provider if package

        org_embedding_provider_name(organisation)
      end

      # The custom leg alone (org column, defaulting to OpenAI = prior behaviour).
      def org_embedding_provider_name(organisation)
        (organisation&.embedding_provider.presence || ::AiCredential::PROVIDER_OPENAI).downcase
      end
      private_class_method :org_embedding_provider_name

      # Embedding credentials live in their OWN org columns (embedding_*), separate
      # from chat. Falls back to the system AiCredential for the provider.
      # @return [Hash] :api_key, :organization_id, :api_base, :model,
      #   :additional_config (nil on the BYOK path — org columns carry no such
      #   config, so a google BYOK embedding setup fails fast in the provider),
      #   :credential (resolved system AiCredential; nil on BYOK).
      def resolve_embedding_credentials(provider_name, organisation, package = curated_package(organisation))
        credential = package&.embedding_credential
        return curated_embedding_resolution(package, credential) if credential&.provider == provider_name

        if organisation_has_own_embedding?(organisation, provider_name)
          { api_key: organisation.embedding_access_token,
            organization_id: organisation.embedding_organization_id,
            api_base: organisation.embedding_api_base,
            model: organisation.embedding_model,
            additional_config: nil, credential: nil }
        else
          credential = AiCredential.active_for_provider(provider_name)
          unless credential&.enabled?
            raise MissingCredentialError,
                  "No active credential configured for provider #{provider_name.inspect}"
          end
          ensure_embedding_purpose!(credential)
          { api_key: credential.access_token,
            organization_id: credential.organization_id,
            # Column first, legacy JSON second (#effective_api_base) — the same
            # precedence the curated leg and #space_credential use. Reading only
            # additional_config['uri_base'] here left a system openai_compatible
            # credential that fills the api_base COLUMN (every row written since S2,
            # and all three EU presets) with no endpoint at all, which the provider
            # then raised on. It also made the endpoint invisible to the switch
            # guard, whose whole job is telling two deployments apart.
            api_base: credential.effective_api_base,
            model: credential.default_model,
            additional_config: credential.additional_config, credential: credential }
        end
      end

      # The curated embedding leg. Two things are taken from the PACKAGE, not
      # from the credential (E11): the model VERBATIM and the dimension — the
      # package owns the whole vector-space triple, so a model change on a shared
      # credential can no longer move the embedding lane (and with it the reindex
      # obligation) of every package that references it.
      #
      # api_base reads the column first (#effective_api_base), unlike the system
      # leg above, which only knows the legacy additional_config['uri_base']. The
      # EU presets fill the COLUMN, so a curated Mistral package resolved the
      # legacy way would build an endpoint-less provider.
      #
      # KNOWN LIMIT, not a bug of this branch: the model is verbatim in the CALL,
      # but the provenance stamp derived from the built provider
      # (Indexer::EmbeddingColumns → Provider#default_embedding_model) comes from
      # a CONSTANT for openai and google. A curated package on those two providers
      # therefore stamps its spaces with the constant, not with embedding_model.
      # Pre-existing (the same is true of an org's own embedding_model column) and
      # deliberately not repaired here: changing it would relabel every existing
      # space, i.e. make every stamped row stale at once.
      def curated_embedding_resolution(package, credential)
        # nil-guard (adversarial review P2-B1): a custom-kind row carries no
        # embedding credential, and `nil == nil` on the provider match would
        # otherwise route it here and die on NoMethodError instead of the
        # domain error every caller of this seam knows how to handle.
        if credential.nil?
          raise MissingCredentialError,
                "Package #{package.name.inspect} references no embedding credential"
        end
        unless credential.enabled?
          raise MissingCredentialError,
                "Embedding credential #{credential.id} of package #{package.name.inspect} is disabled"
        end
        ensure_embedding_purpose!(credential)

        { api_key: credential.access_token,
          organization_id: credential.organization_id,
          api_base: credential.effective_api_base,
          model: package.embedding_model,
          additional_config: credential.additional_config, credential: credential }
      end
      private_class_method :curated_embedding_resolution

      # Gate and routing must judge the same call the same way. The gate
      # (Organisation#has_valid_embedding_configuration?) has asked for an
      # EMBEDDING purpose since R1, while this resolution asked only for
      # `enabled` — so a chat-only credential made the gate say no while the
      # factory happily built an embedder on it, and the mismatch surfaced as a
      # provider-side error far from its cause.
      #
      # BEHAVIOUR CHANGE on the custom path, deliberately: a system credential
      # with purpose 'chat' used to carry embeddings and now raises. It is the
      # same refusal the gate already spoke, moved to where the call happens.
      def ensure_embedding_purpose!(credential)
        return if AiCredentialPricing::EMBEDDING_PURPOSES.include?(credential.purpose)

        raise MissingCredentialError,
              "Credential #{credential.id} (#{credential.provider}) has purpose " \
              "#{credential.purpose.inspect} and cannot serve embeddings"
      end
      private_class_method :ensure_embedding_purpose!

      def organisation_has_own_embedding?(organisation, provider_name)
        organisation.respond_to?(:has_own_embedding_credentials?) &&
          organisation.has_own_embedding_credentials?(provider_name)
      end

      # Embedding-dim precedence (doc/embedding_v2_multidim_plan.md §3.2):
      # org.embedding_dims > credential additional_config['embedding_dims'] >
      # provider default. Returns nil when NEITHER is set — the provider then
      # falls back to DEFAULT_EMBEDDING_DIMS in its guard and sends no explicit
      # dimension param, keeping the request byte-identical to pre-v2. The dim is
      # part of the vector-space triple: a 1024-space must reject a 1536 vector.
      #
      # `credential_config` is the system credential's additional_config (nil on
      # the org BYOK path) — admin-entered, UNVALIDATED JSON, so it passes the
      # same gate as the validated org column: strict Integer parsing (garbage
      # never becomes 0, non-numeric types never raise) + the SUPPORTED_DIMS
      # allowlist. An out-of-range value (a dimension with no storage lane, or a
      # plain typo) is IGNORED with a warn log instead of raising, so one credential typo
      # cannot take down embeddings for every org on that credential — the effective
      # dim then falls back to the default.
      # `package` (E11): a curated package's dimension wins outright — it is the
      # half of the triple that has to match its model, and the two are validated
      # side by side on the package. The org column is not consulted as a
      # fallback: a leftover 1536 there must not silently reshape a 1024 package.
      def resolve_embedding_dims(organisation, credential_config, package = nil)
        explicit = if package
                     package.embedding_dims
                   else
                     organisation.try(:embedding_dims) || credential_config&.dig('embedding_dims')
                   end
        # Integer(exception: false) returns nil for garbage strings AND wrong
        # types (false/Array/Hash raise TypeError → nil) — unlike .to_i, which
        # turns 'abc' into 0 and raises NoMethodError on non-numerics.
        dims = Integer(explicit, exception: false)
        return dims if dims && ::Organisation::SUPPORTED_DIMS.include?(dims)

        unless explicit.nil?
          Rails.logger.warn(
            "Lalabase::Llm::Factory: ignoring unsupported embedding_dims #{explicit.inspect} " \
            "(allowed: #{::Organisation::SUPPORTED_DIMS.join(', ')})"
          )
        end
        nil
      end
    end
  end
end
