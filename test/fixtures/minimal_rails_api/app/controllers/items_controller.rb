class ItemsController < ApplicationController
  def index
    render json: Item.order(:position).map { |item| item_payload(item) }
  end

  def create
    item = Item.create!(item_params)
    render json: item_payload(item), status: :created, location: "/items/#{item.id}"
  end

  private
    def item_params
      params.expect(item: [:name])
    end

    def item_payload(item)
      {
        id: item.id,
        name: item.name,
        position: item.position,
        created_at: item.created_at.utc.iso8601(3)
      }
    end
end
