# frozen_string_literal: true

# What an hour of audio costs on a speech credential (purpose `speech`), in
# cents: live speech recognition is billed by the length of the audio, not by
# tokens. Empty on every other credential.
class AddAudioCostPerHourCentsToAiCredentials < ActiveRecord::Migration[8.1]
  def change
    add_column :ai_credentials, :audio_cost_per_hour_cents, :integer
  end
end
