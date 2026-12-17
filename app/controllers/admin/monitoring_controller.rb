# frozen_string_literal: true

module Admin
  class MonitoringController < ApplicationController
    def index
      @commit_hash = Lalabase::Deployment.commit
      @last_deployed_at = Lalabase::Deployment.deployed_at
    end
  end
end
